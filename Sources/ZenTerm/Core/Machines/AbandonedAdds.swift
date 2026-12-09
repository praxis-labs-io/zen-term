import AppLog
import Foundation
import TerminalKit

// Removes a machine whose add was cancelled after its request reached the server, which finishes an add it has begun.
@MainActor
final class AbandonedAdds {
    typealias Remove = @MainActor (_ machine: String) async throws -> Void
    typealias After = (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void

    private struct Abandoned {
        let existing: Set<String>
        let ticket: Int
    }

    private let machines: @MainActor () -> [TerminalKit.Machine]
    private let remove: Remove
    private let after: After
    private let center: NotificationCenter
    private var abandoned: [String: Abandoned] = [:]
    private var tickets = 0
    private var observer: NSObjectProtocol?

    init(
        machines: @escaping @MainActor () -> [TerminalKit.Machine], remove: @escaping Remove,
        center: NotificationCenter = .default,
        after: @escaping After = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
        }
    ) {
        self.machines = machines
        self.remove = remove
        self.after = after
        self.center = center
        observer = center.addObserver(forName: .machinesDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
    }

    convenience init(server: TerminalServer) {
        self.init(
            machines: { [weak server] in server?.machines ?? [] },
            remove: { [weak server] name in try await server?.change(.remove, machine: name) })
    }

    isolated deinit {
        observer.map(center.removeObserver)
    }

    // A new add of the target owns it from here, so a retry is never taken for the one it replaced.
    func startAdding(_ target: String) -> Set<String> {
        abandoned[target] = nil
        return Set(machines().map(\.id))
    }

    // Waits as long as an add may run, then lets the target go.
    func abandon(_ target: String, existing: Set<String>) {
        tickets += 1
        let ticket = tickets
        abandoned[target] = Abandoned(existing: existing, ticket: ticket)
        sweep()
        after(MachineAdd.timeout) { [weak self] in
            if self?.abandoned[target]?.ticket == ticket { self?.abandoned[target] = nil }
        }
    }

    private func sweep() {
        for machine in machines() {
            guard let target = Self.target(of: machine, in: abandoned.keys),
                let entry = abandoned[target], !entry.existing.contains(machine.id)
            else { continue }
            abandoned[target] = nil
            let name = machine.name
            Task { [remove] in
                do {
                    try await remove(name)
                } catch {
                    Log.info("removing cancelled add \(name) failed: \(error.localizedDescription)", category: .server)
                }
            }
        }
    }

    // The server stores `user@host:port` as `ssh://user@host:port`.
    private static func target(of machine: TerminalKit.Machine, in targets: some Sequence<String>) -> String? {
        targets.first { machine.target == $0 || machine.target == "ssh://\($0)" }
    }
}
