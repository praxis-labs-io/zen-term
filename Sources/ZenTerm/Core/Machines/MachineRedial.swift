import AppKit
import AppLog
import Network
import TerminalKit

// Asks the server to dial its machines when one is likely back, ahead of the server's backoff of up to 30 s.
@MainActor
final class MachineRedial {
    typealias Dial = @MainActor (_ machine: String, _ done: @escaping @MainActor () -> Void) -> Void
    typealias WatchNetwork = (_ onUp: @escaping @MainActor () -> Void) -> Any

    private let machines: @MainActor () -> [TerminalKit.Machine]
    private let dial: Dial
    private var dialing: Set<String> = []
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
                    } catch {
                        Log.info("redial of machine \(name) failed: \(error.localizedDescription)", category: .server)
                    }
                    done()
                }
            })
    }

    func reconnect(_ machine: String) {
        start(machine)
    }

    private func redialInBackground() {
        for machine in machines() where Self.redialsInBackground(machine.state) { start(machine.name) }
    }

    // A dial cannot log in or update, and each failed key login counts against the host's limit on tries.
    private static func redialsInBackground(_ state: TerminalKit.Machine.State) -> Bool {
        switch state {
        case .connecting, .unreachable: true
        case .connected, .needsLogin, .needsUpdate: false
        }
    }

    private func start(_ machine: String) {
        guard dialing.insert(machine).inserted else { return }
        dial(machine) { [weak self] in self?.dialing.remove(machine) }
    }

    nonisolated static func watchSystemNetwork(_ onUp: @escaping @MainActor () -> Void) -> Any {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { onUp() } }
        }
        monitor.start(queue: DispatchQueue(label: "ZenTerm.MachineRedial.network"))
        return monitor
    }
}
