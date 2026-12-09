import ControlProtocol
import Foundation
import TerminalKit
import Testing

@testable import ZenTerm

// The bundled CLI for a machine setup, holding each run until the test finishes it.
@MainActor
final class FakeMachineCLI {
    enum Call: Equatable {
        case add(MachineAdd, token: String?)
        case change(MachineChange, machine: String)
    }

    private(set) var calls: [Call] = []
    private(set) var deadlines: [MachineDeadline] = []
    private(set) var started: [String] = []
    private(set) var abandoned: [Abandoned] = []
    private(set) var released: [String] = []
    var existing: Set<String> = []
    var targetTaken = false

    struct Abandoned: Equatable {
        let target: String
        let existing: Set<String>
    }
    private var waiting: [CheckedContinuation<Result<AddedMachine, Error>, Never>] = []

    var isWaiting: Bool { !waiting.isEmpty }

    var runner: MachineSetup.Runner {
        MachineSetup.Runner(
            add: { [self] add, askpass, deadline in
                calls.append(.add(add, token: askpass?.environment[ControlEndpoint.askpassTokenKey]))
                deadlines.append(deadline)
                return try await next().get()
            },
            change: { [self] change, machine, deadline in
                deadlines.append(deadline)
                calls.append(.change(change, machine: machine))
                _ = try await next().get()
            },
            claim: { [self] target in
                guard !targetTaken else { return nil }
                started.append(target)
                return InFlightAdds.Claim(
                    existing: existing,
                    abandon: { [self] in abandoned.append(Abandoned(target: target, existing: existing)) },
                    release: { [self] in released.append(target) })
            })
    }

    private func next() async -> Result<AddedMachine, Error> {
        await withCheckedContinuation { waiting.append($0) }
    }

    func finish(_ result: Result<AddedMachine, Error>) {
        guard !waiting.isEmpty else {
            Issue.record("nothing is running")
            return
        }
        waiting.removeFirst().resume(returning: result)
    }
}

extension MachineSetup {
    static func neverRuns(_ job: Job) -> MachineSetup {
        MachineSetup(
            job: job,
            runner: Runner(
                add: { _, _, _ in throw CancellationError() }, change: { _, _, _ in throw CancellationError() },
                claim: { _ in .untracked }),
            logins: MachineLogins(after: { _, _ in }), loginAskpass: { _ in nil })
    }
}
