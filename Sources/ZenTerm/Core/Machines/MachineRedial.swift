import AppKit
import AppLog
import Network
import TerminalKit
import WorktreeKit
import os

// Asks the server to dial its machines when one is likely back, ahead of the server's backoff of up to 30 s.
@MainActor
final class MachineRedial {
    typealias Dial = @MainActor (_ machine: String, _ done: @escaping @MainActor (_ failure: Error?) -> Void) -> Void
    typealias Ended = @MainActor (_ failure: Error?) -> Void
    typealias WatchNetwork = (_ onUp: @escaping @MainActor () -> Void) -> Any

    private let machines: @MainActor () -> [TerminalKit.Machine]
    private let dial: Dial
    // A machine mid-dial maps to whether another dial was asked for meanwhile, which runs once that one ends.
    private var dialing: [String: Bool] = [:]
    private var waiting: [String: [Ended]] = [:]
    private var networkWatch: Any?

    init(
        machines: @escaping @MainActor () -> [TerminalKit.Machine], dial: @escaping Dial,
        wakes: NotificationCenter = NSWorkspace.shared.notificationCenter,
        watchNetwork: WatchNetwork = MachineRedial.watchSystemNetwork
    ) {
        self.machines = machines
        self.dial = dial
        // swiftlint:disable:next discarded_notification_center_observer - the redial lives as long as its server
        _ = wakes.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redialInBackground() }
        }
        networkWatch = watchNetwork { [weak self] in self?.redialInBackground() }
    }

    convenience init(server: TerminalServer) {
        self.init(
            machines: { [weak server] in server?.machines ?? [] },
            dial: { [weak server] name, done in
                Task {
                    do {
                        try await server?.connectMachine(named: name)
                        done(nil)
                    } catch {
                        Log.info("redial of machine \(name) failed: \(error.localizedDescription)", category: .server)
                        done(error)
                    }
                }
            })
    }

    // `ended` runs once the dials this one joined are over, with the last one's failure.
    func reconnect(_ machine: String, ended: Ended? = nil) {
        if let ended { waiting[machine, default: []].append(ended) }
        start(machine)
    }

    private func redialInBackground() {
        for machine in machines() where Self.redialsInBackground(machine.state) { start(machine.name) }
    }

    // machine.connect restarts a dial already running, a dial cannot log in or update, and each failed key login
    // counts against the host's limit on tries.
    private static func redialsInBackground(_ state: TerminalKit.Machine.State) -> Bool {
        switch state {
        case .unreachable: true
        case .connecting, .connected, .needsLogin, .needsUpdate: false
        }
    }

    private func start(_ machine: String) {
        guard dialing[machine] == nil else {
            dialing[machine] = true
            return
        }
        dialing[machine] = false
        dial(machine) { [weak self] failure in self?.ended(machine, failure: failure) }
    }

    private func ended(_ machine: String, failure: Error?) {
        let again = dialing.removeValue(forKey: machine) ?? false
        if again { return start(machine) }
        for ended in waiting.removeValue(forKey: machine) ?? [] { ended(failure) }
    }

    // The monitor reports the path it starts on, and can repeat a path, and neither is a change.
    nonisolated static func watchSystemNetwork(_ onUp: @escaping @MainActor () -> Void) -> Any {
        let monitor = NWPathMonitor()
        let last = OSAllocatedUnfairLock<NWPath?>(initialState: nil)
        monitor.pathUpdateHandler = { path in
            let previous = last.withLock { last in
                defer { last = path }
                return last
            }
            guard let previous, previous != path, path.status == .satisfied else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { onUp() } }
        }
        monitor.start(queue: DispatchQueue(label: "ZenTerm.MachineRedial.network"))
        return monitor
    }
}
