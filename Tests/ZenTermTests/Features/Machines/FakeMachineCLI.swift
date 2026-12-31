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
    private struct Run {
        let subject: String
        let end: CheckedContinuation<Result<AddedMachine, Error>, Never>
    }
    private var waiting: [Run] = []
    private var runsBegun = 0
    private var awaitingRuns: [(count: Int, resume: CheckedContinuation<Void, Never>)] = []

    var isWaiting: Bool { !waiting.isEmpty }

    var runner: MachineSetup.Runner {
        MachineSetup.Runner(
            add: { [self] add, askpass, deadline in
                calls.append(.add(add, token: askpass?.environment[ControlEndpoint.askpassTokenKey]))
                deadlines.append(deadline)
                return try await next(add.target).get()
            },
            change: { [self] change, machine, deadline in
                deadlines.append(deadline)
                calls.append(.change(change, machine: machine))
                _ = try await next(machine).get()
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

    private func next(_ subject: String) async -> Result<AddedMachine, Error> {
        await withCheckedContinuation { end in
            waiting.append(Run(subject: subject, end: end))
            runsBegun += 1
            let due = awaitingRuns.filter { $0.count <= runsBegun }
            awaitingRuns.removeAll { $0.count <= runsBegun }
            for run in due { run.resume.resume() }
        }
    }

    // Returns once this many runs have begun, ended ones included.
    func begun(_ count: Int) async {
        guard runsBegun < count else { return }
        await withCheckedContinuation { awaitingRuns.append((count, $0)) }
    }

    func finish(_ result: Result<AddedMachine, Error>) {
        guard !waiting.isEmpty else {
            Issue.record("nothing is running")
            return
        }
        waiting.removeFirst().end.resume(returning: result)
    }

    func finish(_ subject: String, _ result: Result<AddedMachine, Error>) {
        guard let index = waiting.firstIndex(where: { $0.subject == subject }) else {
            Issue.record("nothing is running for \(subject)")
            return
        }
        waiting.remove(at: index).end.resume(returning: result)
    }

    func token(for target: String) -> String? {
        calls.reversed().lazy.compactMap { call in
            guard case .add(let add, let token) = call, add.target == target else { return nil }
            return token
        }.first
    }
}

extension MachineSetup {
    func nextChange() async {
        var listening: Observation?
        await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<Void, Never>? = continuation
            listening = observe { _ in
                waiting?.resume()
                waiting = nil
            }
        }
        withExtendedLifetime(listening) {}
    }

    static func neverRuns(_ job: Job) -> MachineSetup {
        MachineSetup(
            job: job,
            runner: Runner(
                add: { _, _, _ in throw CancellationError() }, change: { _, _, _ in throw CancellationError() },
                claim: { _ in .untracked }),
            logins: MachineLogins(after: { _, _ in }), loginAskpass: { _ in nil })
    }
}
