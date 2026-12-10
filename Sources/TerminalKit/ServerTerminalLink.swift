import Foundation
import ServerKit

// Joins an external-backend surface to its server terminal: input, size, focus and display out, output in.
final class ServerTerminalLink: ExternalTerminalIO, @unchecked Sendable {
    let key: ObjectIdentifier
    weak var surface: GhosttySurface?
    private weak var server: TerminalServer?
    private let lock = NSLock()
    // Held while output reaches the surface, so a bind's held paint goes in before any later output.
    private let feeding = NSLock()
    // Parsing a paint of 10,000 lines takes longer than a frame, so held output reaches the surface off main.
    private let draining = DispatchQueue(label: "zenterm.server.link.draining")
    private var attachment: ServerAttachment?
    private var unsent = Data()
    private var holds: [InputHold] = []
    private var lastHold = 0
    private var held = Data()
    private var lastSize: (columns: Int, rows: Int)?
    private var lastFocus: Bool?
    private var isShown = false
    private var lastDisplay = ViewerDisplay()
    private var output: GhosttyExternalIO?
    private var isEnded = false
    private var sizeWaiters: [CheckedContinuation<Void, Never>] = []
    private var attempt = 0
    private var heldOutput = Data()
    private var isDraining = false
    private let inputCutoff: InputCutoff
    private var linkState = TerminalLinkState.connected
    private var cutoffRun = 0
    // The server lists a machine connected before it reattaches each viewer, and tells a viewer only by repainting it.
    // Output and machine events reach the link on different queues, so the repaint is told by its stream position.
    private var resume = (listed: false, repainted: false)
    private var offlineAt: UInt64 = 0
    private var lastOutputAt: UInt64 = 0

    @MainActor var address: String?
    // A detached link's surface closing leaves its terminal running.
    @MainActor var isDetached = false
    let pane: String
    // The pane's token, which a child's run names as its parent.
    let token: String?
    @MainActor var awaitsRelaunchOutcome: Bool

    init(
        surface: GhosttySurface, server: TerminalServer, pane: String, token: String?, awaitsRelaunchOutcome: Bool,
        inputCutoff: InputCutoff
    ) {
        key = ObjectIdentifier(surface)
        self.surface = surface
        self.server = server
        self.pane = pane
        self.token = token
        self.awaitsRelaunchOutcome = awaitsRelaunchOutcome
        self.inputCutoff = inputCutoff
    }

    var state: TerminalLinkState { lock.withLock { linkState } }

    func linkDropped() {
        let run: Int? = lock.withLock {
            guard !isEnded, linkState == .connected else { return nil }
            linkState = .reconnecting
            cutoffRun += 1
            return cutoffRun
        }
        guard let run else { return }
        reportState()
        inputCutoff.arm { [weak self] in self?.cutOffInput(run) }
    }

    func linkRestored() {
        if lock.withLock({ restoreLink() }) { reportState() }
    }

    // Only the machine's own state ends Not Connected: a reattach can land before the server lists the machine back.
    private func restoreLink() -> Bool {
        guard !isEnded, linkState != .connected else { return false }
        if case .unreachable = linkState { return false }
        linkState = .connected
        return true
    }

    // The server keeps a relayed stream open while its machine is offline, so the machine's state says it is down.
    func machineWentOffline(_ machine: String, at position: UInt64) {
        let changed = lock.withLock {
            guard !isEnded else { return false }
            let isSameOutage = linkState == .unreachable(machine: machine) && !resume.listed
            if !isSameOutage {
                offlineAt = position
                resume = (false, lastOutputAt > position)
            }
            guard linkState != .unreachable(machine: machine) else { return false }
            linkState = .unreachable(machine: machine)
            return true
        }
        if changed { reportState() }
    }

    func machineCameBack() {
        let streamDown: Bool? = lock.withLock {
            guard !isEnded, case .unreachable = linkState, !resume.listed else { return nil }
            resume.listed = true
            guard attachment?.isStreamUp == true else {
                linkState = .connected
                return true
            }
            return resumed() ? false : nil
        }
        guard let streamDown else { return }
        if streamDown { linkDropped() } else { reportState() }
    }

    private func resumed() -> Bool {
        guard resume.listed, resume.repainted else { return false }
        linkState = .connected
        return true
    }

    private func cutOffInput(_ run: Int) {
        let cut = lock.withLock {
            guard !isEnded, linkState == .reconnecting, run == cutoffRun else { return false }
            linkState = .waiting
            return true
        }
        if cut { reportState() }
    }

    // Reports the state current on arrival, so reports hopping to main from different threads never land stale.
    private func reportState() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { self.server?.linkStateChanged(self, self.state) }
        }
    }

    var feed: GhosttyExternalIO? {
        get { lock.withLock { output } }
        set { lock.withLock { output = newValue } }
    }

    var size: (columns: Int, rows: Int)? { lock.withLock { lastSize } }

    enum Binding { case bound, ended, resized }

    // A surface is born at a provisional size, and an attach at it reflows the screen narrower for good.
    func awaitLaidOutSize(within timeout: TimeInterval) async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let isReady = lock.withLock {
                guard lastSize == nil, !isEnded else { return true }
                sizeWaiters.append(waiter)
                return false
            }
            if isReady { return waiter.resume() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.releaseSizeWaiters() }
        }
    }

    private func releaseSizeWaiters() {
        let waiters = lock.withLock {
            defer { sizeWaiters = [] }
            return sizeWaiters
        }
        for waiter in waiters { waiter.resume() }
    }

    var display: ViewerDisplay? { lock.withLock { lastDisplay == ViewerDisplay() ? nil : lastDisplay } }

    // Each attach is an attempt, and only the current attempt's output reaches the surface.
    func beginAttempt() -> Int {
        lock.withLock {
            attempt += 1
            heldOutput = Data()
            return attempt
        }
    }

    // A pane resized while its attach was in flight was painted at the old size: that attempt's output is dropped.
    func bind(_ attachment: ServerAttachment, attachedAt size: (columns: Int, rows: Int), attempt: Int) -> Binding {
        var restored = false
        let binding: Binding = lock.withLock {
            guard !isEnded, attempt == self.attempt else { return .ended }
            if let lastSize, lastSize != size {
                self.attempt += 1
                heldOutput = Data()
                return .resized
            }
            self.attachment = attachment
            if lastDisplay != ViewerDisplay() { attachment.report(lastDisplay) }
            if let lastFocus { attachment.focus(lastFocus) }
            attachment.show(isShown)
            if !unsent.isEmpty { attachment.write(unsent) }
            unsent = Data()
            lastFocus = nil
            isDraining = true
            restored = attachment.isStreamUp && restoreLink()
            return .bound
        }
        if restored { reportState() }
        if binding == .bound { draining.async { [self] in feedHeldOutput() } }
        return binding
    }

    // Off main and behind any held output, since a long text parses slower than a frame.
    func show(_ text: Data) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            draining.async { [self] in
                feeding.lock()
                defer { feeding.unlock() }
                feed?.feed(text)
                done.resume()
            }
        }
    }

    private func feedHeldOutput() {
        feeding.lock()
        defer { feeding.unlock() }
        let (held, target): (Data, GhosttyExternalIO?) = lock.withLock {
            defer {
                heldOutput = Data()
                isDraining = false
            }
            return (heldOutput, output)
        }
        if !held.isEmpty { target?.feed(held) }
    }

    @discardableResult
    func end() -> ServerAttachment? {
        defer { releaseSizeWaiters() }
        return lock.withLock {
            isEnded = true
            output = nil
            defer { attachment = nil }
            return attachment
        }
    }

    func receive(_ event: ServerAttachment.Event, from attempt: Int) {
        switch event {
        case .output(let bytes, let position):
            feeding.lock()
            defer { feeding.unlock() }
            var repainted = false
            let target: GhosttyExternalIO? = lock.withLock {
                guard attempt == self.attempt, !isEnded else { return nil }
                lastOutputAt = max(lastOutputAt, position)
                if case .unreachable = linkState, !resume.repainted, position > offlineAt {
                    resume.repainted = true
                    repainted = resumed()
                }
                guard attachment != nil, !isDraining else {
                    heldOutput.append(bytes)
                    return nil
                }
                return output
            }
            target?.feed(bytes)
            if repainted { reportState() }
        case .detached:
            guard lock.withLock({ attempt == self.attempt }) else { return }
            linkDropped()
        case .reattached:
            guard lock.withLock({ attempt == self.attempt }) else { return }
            linkRestored()
        case .ended(let ending):
            guard lock.withLock({ attempt == self.attempt }) else { return }
            feedHeldOutput()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated { self.server?.ended(self, ending) }
            }
        }
    }

    // Writes under the lock, as `releaseInput` does, so no write passes a release on another thread.
    func surfaceWrote(_ bytes: Data) {
        lock.withLock {
            guard holds.isEmpty else { return held.append(bytes) }
            target(for: bytes)?.write(bytes)
        }
    }

    // Input made from here on waits until this hold and every earlier one are released.
    func holdInput() -> Int {
        lock.withLock {
            lastHold += 1
            holds.append(InputHold(id: lastHold, start: held.count))
            return lastHold
        }
    }

    func releaseInput(_ id: Int) {
        lock.withLock {
            guard let index = holds.firstIndex(where: { $0.id == id }) else { return }
            holds[index].isReleased = true
            while let first = holds.first, first.isReleased {
                holds.removeFirst()
                let end = holds.first?.start ?? held.count
                let bytes = Data(held.prefix(end))
                held = Data(held.dropFirst(end))
                holds = holds.map { InputHold(id: $0.id, start: $0.start - end, isReleased: $0.isReleased) }
                if !bytes.isEmpty { target(for: bytes)?.write(bytes) }
            }
        }
    }

    private struct InputHold {
        let id: Int
        let start: Int
        var isReleased = false
    }

    private func target(for bytes: Data) -> ServerAttachment? {
        switch linkState {
        case .waiting, .unreachable: return nil
        case .connected, .direct, .reconnecting: break
        }
        guard !isEnded else { return nil }
        if attachment == nil { unsent.append(bytes) }
        return attachment
    }

    // Nil unless connected: input to an offline or reconnecting pane is already dropped or held.
    @MainActor var connectedMachine: String? {
        state == .connected ? address.flatMap { TerminalAddress.machine(of: $0) } : nil
    }

    var unsentForTesting: Data { lock.withLock { unsent } }

    var attemptsForTesting: Int { lock.withLock { attempt } }

    // Input typed for a terminal that turned out gone was never meant for the one started in its place.
    func dropUnsentInput() {
        lock.withLock { unsent = Data() }
    }

    func surfaceAnswered(_ bytes: Data) {
        let target: ServerAttachment? = lock.withLock { isEnded ? nil : attachment }
        target?.answer(bytes)
    }

    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            lastSize = (columns, rows)
            return attachment
        }
        releaseSizeWaiters()
        target?.resize(columns: columns, rows: rows)
        updateDisplay {
            $0.cellWidth = cellWidth
            $0.cellHeight = cellHeight
        }
    }

    func surfaceFocused(_ focused: Bool) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            if attachment == nil { lastFocus = focused }
            return attachment
        }
        target?.focus(focused)
    }

    var shown: Bool { lock.withLock { isShown } }

    func surfaceShown(_ shown: Bool) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            isShown = shown
            return attachment
        }
        target?.show(shown)
    }

    func surfaceInterrupted(_ done: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            guard let address, let server else { return done(false) }
            server.interrupt(address, done)
        }
    }

    func surfaceThemed(_ theme: TerminalTheme) {
        updateDisplay {
            $0.background = theme.background.hex
            $0.foreground = theme.foreground.hex
            $0.cursor = theme.cursor.hex
            $0.palette = theme.ansi.map(\.hex)
        }
    }

    // Reports under the lock, so a theme on the main thread and a cell size on the IO thread reach the server in order.
    private func updateDisplay(_ change: (inout ViewerDisplay) -> Void) {
        lock.withLock {
            guard !isEnded else { return }
            var display = lastDisplay
            change(&display)
            guard display != lastDisplay else { return }
            lastDisplay = display
            attachment?.report(display)
        }
    }

    func surfaceTerminated() {
        MainActor.assumeIsolated { server?.terminated(self) }
    }
}
