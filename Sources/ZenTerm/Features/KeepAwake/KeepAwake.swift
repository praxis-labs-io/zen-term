import Foundation
import ServerKit
import ZenTermCore

extension Notification.Name {
    static let keepAwakeDidChange = Notification.Name("ZenTerm.keepAwakeDidChange")
}

// The person's hold on idle sleep, and the `zen awake` holds each machine's server keeps for its panes.
final class KeepAwake {
    enum Until: Equatable {
        case turnedOff, agentsFinish
        case duration(TimeInterval)
    }

    // Only the ends you did not trigger: turning it off yourself has no release.
    enum Release: Equatable {
        case agentsFinished
        case timeUp(TimeInterval)
        case battery(percent: Int)
    }

    enum Refusal: Equatable {
        case nothingWorking
        case battery(percent: Int, stop: Int)
        case system
        // The hold is on; only its display was refused.
        case display
    }

    struct Hold: Equatable {
        let until: Until
        let endsAt: Date?
        fileprivate(set) var graceEndsAt: Date?
    }

    struct PaneHolds: Equatable {
        struct Machine: Equatable {
            let name: String
            let count: Int
        }

        var here = 0
        var machines: [Machine] = []

        init(_ addresses: Set<String> = []) {
            var counts: [String: Int] = [:]
            for address in addresses {
                guard let machine = TerminalAddress.machine(of: address) else {
                    here += 1
                    continue
                }
                counts[machine, default: 0] += 1
            }
            machines = counts.sorted { $0.key < $1.key }.map { Machine(name: $0.key, count: $0.value) }
        }
    }

    struct Settings: Equatable {
        var keepsDisplayOn: Bool
        var batteryStop: Int?
        var grace: TimeInterval
    }

    private(set) var hold: Hold?
    private(set) var paneHolds = PaneHolds()
    var endPaneHolds: (_ machine: String?, _ done: @escaping (_ ended: Bool) -> Void) -> Void = { $1(true) }
    private var heldAddresses: Set<String> = []
    // Hidden from `paneHolds` until the server's events drop them, counted per request so a failed one shows only
    // the holds no other request is ending.
    private var ending: [String: Int] = [:]
    private var batteryStopToast: Release?
    // The choice, which macOS can refuse. `holdsDisplay` is what it granted.
    private(set) var keepsDisplayOn: Bool
    private(set) var holdsDisplay = false
    var onRelease: ((Release) -> Void)?

    private let power: PowerAssertions
    private let batterySource: BatterySource
    private let clock: MainClock
    private let settings: () -> Settings
    private let count: () -> Int
    private var seenDisplaySetting: Bool
    private var lastCount = 0
    private var cancelTimer: MainClock.Cancel?
    private var cancelGrace: MainClock.Cancel?

    init(
        power: PowerAssertions, battery: BatterySource, clock: MainClock,
        settings: @escaping () -> Settings, activeCount: @escaping () -> Int
    ) {
        self.power = power
        batterySource = battery
        self.clock = clock
        self.settings = settings
        count = activeCount
        seenDisplaySetting = settings().keepsDisplayOn
        keepsDisplayOn = seenDisplaySetting
        battery.onChange = { [weak self] in MainActor.assumeIsolated { self?.batteryChanged() } }
    }

    var isOn: Bool { hold != nil || paneHolds.here > 0 }

    var activeCount: Int { count() }

    var battery: BatteryReading? { batterySource.reading }

    var batteryStop: Int? { settings().batteryStop }

    @discardableResult
    func start(_ until: Until? = nil, keepsDisplayOn display: Bool? = nil) -> Refusal? {
        if until == .agentsFinish, count() == 0 { return .nothingWorking }
        if let percent = percentBelowStop(), let stop = batteryStop { return .battery(percent: percent, stop: stop) }
        let refusal = assertPower(keepingDisplayOn: display ?? keepsDisplayOn)
        if refusal == .system { return refusal }
        if let display { keepsDisplayOn = display }
        if until != nil || hold == nil { begin(until ?? .turnedOff) }
        announce()
        return refusal
    }

    @discardableResult
    func setKeepsDisplayOn(_ display: Bool) -> Refusal? {
        keepsDisplayOn = display
        let refusal = hold == nil ? nil : assertPower(keepingDisplayOn: display)
        announce()
        return refusal
    }

    // Asks this Mac's server even with no hold seen yet, since its events can trail a new hold. Another machine's
    // holds end only from its own End button.
    func turnOff() {
        endHolds(onMachine: nil)
        endOwnHold()
    }

    func endOwnHold() {
        guard hold != nil else { return }
        cancelTimers()
        hold = nil
        releasePower()
        announce()
    }

    func endHolds(on machine: String) { endHolds(onMachine: machine) }

    func paneHoldsChanged(_ addresses: Set<String>) {
        heldAddresses = addresses
        ending = ending.filter { addresses.contains($0.key) }
        if !endBelowBatteryStop() { showPaneHolds() }
    }

    private func endHolds(onMachine machine: String?, then answered: @escaping (_ ended: Bool) -> Void = { _ in }) {
        let addresses = heldAddresses.filter { TerminalAddress.machine(of: $0) == machine }
        for address in addresses { ending[address, default: 0] += 1 }
        showPaneHolds()
        endPaneHolds(machine) { [weak self] success in
            guard let self else { return }
            if !success {
                for address in addresses {
                    guard let count = ending[address] else { continue }
                    ending[address] = count > 1 ? count - 1 : nil
                }
                showPaneHolds()
            }
            answered(success)
        }
    }

    private var shownAddresses: Set<String> { heldAddresses.subtracting(ending.keys) }

    private func showPaneHolds() {
        let holds = PaneHolds(shownAddresses)
        guard holds != paneHolds else { return }
        paneHolds = holds
        announce()
    }

    func activityChanged() {
        let active = count()
        let countChanged = active != lastCount
        lastCount = active
        if !followAgents(active: active), countChanged { announce() }
    }

    // A run-loop timer pauses while the Mac sleeps, so a lid closed mid-hold would stretch the hold by the nap.
    func didWake() {
        guard let current = hold else { return }
        let now = clock.now
        if let endsAt = current.endsAt, let duration = current.until.duration {
            guard endsAt > now else { return release(.timeUp(duration)) }
            armTimer(after: endsAt.timeIntervalSince(now), duration: duration)
        }
        if let graceEndsAt = current.graceEndsAt {
            guard graceEndsAt > now else { return release(.agentsFinished) }
            armGrace(after: graceEndsAt.timeIntervalSince(now))
        }
    }

    @discardableResult
    func settingsChanged() -> Refusal? {
        var refusal: Refusal?
        let display = settings().keepsDisplayOn
        if display != seenDisplaySetting {
            seenDisplaySetting = display
            keepsDisplayOn = display
            if hold != nil { refusal = assertPower(keepingDisplayOn: display) }
        }
        if endBelowBatteryStop() { return nil }
        announce()
        return refusal
    }

    private func followAgents(active: Int) -> Bool {
        guard var current = hold, current.until == .agentsFinish else { return false }
        if active > 0 {
            guard current.graceEndsAt != nil else { return false }
            cancelGrace?()
            cancelGrace = nil
            current.graceEndsAt = nil
            hold = current
            announce()
            return true
        }
        guard current.graceEndsAt == nil else { return false }
        let grace = settings().grace
        guard grace > 0 else {
            release(.agentsFinished)
            return true
        }
        current.graceEndsAt = clock.now.addingTimeInterval(grace)
        hold = current
        armGrace(after: grace)
        announce()
        return true
    }

    private func batteryChanged() {
        if !endBelowBatteryStop() { announce() }
    }

    // This Mac's server ends its panes' holds at the stop on its own check too; asking now ends them with the toast,
    // which waits for the server's answer.
    private func endBelowBatteryStop() -> Bool {
        let panesHere = PaneHolds(shownAddresses).here > 0
        guard hold != nil || panesHere, let percent = percentBelowStop() else { return false }
        guard panesHere else {
            release(.battery(percent: percent))
            return true
        }
        if batteryStopToast == nil { batteryStopToast = .battery(percent: percent) }
        endHolds(onMachine: nil) { [weak self] ended in
            guard ended, let self, let toast = batteryStopToast else { return }
            batteryStopToast = nil
            onRelease?(toast)
        }
        endOwnHold()
        return true
    }

    private func begin(_ until: Until) {
        batteryStopToast = nil
        cancelTimers()
        let duration = until.duration
        hold = Hold(until: until, endsAt: duration.map { clock.now.addingTimeInterval($0) }, graceEndsAt: nil)
        guard let duration else { return }
        armTimer(after: duration, duration: duration)
    }

    private func armTimer(after seconds: TimeInterval, duration: TimeInterval) {
        cancelTimer?()
        cancelTimer = clock.schedule(after: seconds) { [weak self] in
            MainActor.assumeIsolated { self?.release(.timeUp(duration)) }
        }
    }

    private func armGrace(after seconds: TimeInterval) {
        cancelGrace?()
        cancelGrace = clock.schedule(after: seconds) { [weak self] in
            MainActor.assumeIsolated { self?.release(.agentsFinished) }
        }
    }

    private func release(_ reason: Release) {
        cancelTimers()
        hold = nil
        releasePower()
        announce()
        onRelease?(reason)
    }

    // Each machine's server asserts for its own panes' holds.
    private func assertPower(keepingDisplayOn display: Bool) -> Refusal? {
        let held = power.hold(keepingDisplayOn: display)
        holdsDisplay = held == .macAndDisplay
        guard held != .nothing else {
            endOwnHold()
            return .system
        }
        return display && !holdsDisplay ? .display : nil
    }

    private func releasePower() {
        power.release()
        holdsDisplay = false
    }

    private func cancelTimers() {
        cancelTimer?()
        cancelGrace?()
        cancelTimer = nil
        cancelGrace = nil
    }

    private func percentBelowStop() -> Int? {
        guard let stop = batteryStop, let reading = battery, reading.isOnBattery, reading.percent < stop else {
            return nil
        }
        return reading.percent
    }

    private func announce() {
        NotificationCenter.default.post(name: .keepAwakeDidChange, object: self)
    }
}

extension KeepAwake.Until {
    var duration: TimeInterval? {
        if case .duration(let seconds) = self { return seconds }
        return nil
    }
}

extension KeepAwake.Settings {
    init(_ config: GeneralConfig) {
        self.init(
            keepsDisplayOn: config.keepAwakeDisplay, batteryStop: config.keepAwakeBatteryStop.map(Int.init),
            grace: config.keepAwakeGrace)
    }
}
