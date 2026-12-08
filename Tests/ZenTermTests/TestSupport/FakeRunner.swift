import Foundation
import os

@testable import ZenTerm

// Answers MachineCommand from canned replies keyed by argv, and records what ran where.
nonisolated struct Ran: Equatable, Sendable {
    let machine: Machine
    let argv: [String]
    let folder: URL?
}

nonisolated final class FakeRunner: Sendable {
    private struct State {
        var replies: [[String]: Result<Subprocess.Output, Error>] = [:]
        var ran: [Ran] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var ran: [Ran] { state.withLock { $0.ran } }

    func reply(_ argv: [String], _ stdout: String = "", exitingWith status: Int32 = 0) {
        state.withLock { $0.replies[argv] = .success(Subprocess.Output(status: status, stdout: stdout, stderr: "")) }
    }

    func fail(_ argv: [String]) {
        state.withLock { $0.replies[argv] = .failure(MachineCommand.NoServer(machine: "air")) }
    }

    func answer(_ invocation: MachineCommand.Invocation) -> Result<Subprocess.Output, Error> {
        state.withLock {
            $0.ran.append(Ran(machine: invocation.machine, argv: invocation.argv, folder: invocation.folder))
            return $0.replies[invocation.argv]
                ?? .success(Subprocess.Output(status: 128, stdout: "", stderr: "fatal: not a git repository"))
        }
    }
}
