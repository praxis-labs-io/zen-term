import AppLog
import Foundation
import TerminalKit

// The adds running in every window, one per target, and the cleanup of one cancelled after its request reached the
// server, which finishes an add it has begun. hc says nothing between its login and the request, so a cancelled add
// is cleaned up even when it stopped at the login; holding the target keeps that from taking another add's machine.
@MainActor
final class InFlightAdds {
    typealias Remove = @MainActor (_ machine: String) async throws -> Void
    typealias After = (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void

    struct Claim {
        // The ids of the machines already added as the claim was taken.
        let existing: Set<String>
        let abandon: () -> Void
        let release: () -> Void

        static let untracked = Claim(existing: [], abandon: {}, release: {})
    }

    private struct Abandoned {
        let existing: Set<String>
        let ticket: Int
    }

    private let machines: @MainActor () -> [TerminalKit.Machine]
    private let remove: Remove
    private let after: After
    private let center: NotificationCenter
    private var claimed: [String: Int] = [:]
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

    // Nil while another add of the target runs. A new add owns the target from here, so a cancelled one's cleanup
    // never takes the machine it adds.
    func claim(_ target: String) -> Claim? {
        let key = MachineAdd.storedTarget(target)
        guard claimed[key] == nil else { return nil }
        tickets += 1
        let ticket = tickets
        claimed[key] = ticket
        abandoned[key] = nil
        let existing = Set(machines().map(\.id))
        return Claim(
            existing: existing,
            abandon: { [weak self] in self?.end(key, ticket, abandoning: existing) },
            release: { [weak self] in self?.end(key, ticket, abandoning: nil) })
    }

    // An abandoned target waits as long as an add may run, then is let go.
    private func end(_ key: String, _ ticket: Int, abandoning existing: Set<String>?) {
        guard claimed[key] == ticket else { return }
        claimed[key] = nil
        guard let existing else { return }
        abandoned[key] = Abandoned(existing: existing, ticket: ticket)
        sweep()
        after(MachineAdd.timeout) { [weak self] in
            if self?.abandoned[key]?.ticket == ticket { self?.abandoned[key] = nil }
        }
    }

    private func sweep() {
        for machine in machines() {
            let key = MachineAdd.storedTarget(machine.target)
            guard let entry = abandoned[key], !entry.existing.contains(machine.id) else { continue }
            abandoned[key] = nil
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
}
