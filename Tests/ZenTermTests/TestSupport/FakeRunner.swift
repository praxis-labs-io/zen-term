import Foundation
import os

@testable import ZenTerm

// Answers MachineCommand from canned replies keyed by argv, or as git in a repo a test names, and records what ran where.
nonisolated struct Ran: Equatable, Sendable {
    let machine: Machine
    let argv: [String]
    let folder: URL?
}

nonisolated final class FakeRunner: Sendable {
    private struct State {
        var replies: [[String]: Result<Subprocess.Output, Error>] = [
            ["xcode-select", "-p"]: .success(Subprocess.Output(status: 0, stdout: "/Library/Developer", stderr: ""))
        ]
        var ran: [Ran] = []
        var repos: [String: String] = [:]
    }

    static let factsArgv = [
        "git", "rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel", "HEAD", "--abbrev-ref", "HEAD",
    ]
    private static let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"

    // Starts answering every MachineCommand; the test's tearDown clears runOverrideForTesting.
    static func install() -> FakeRunner {
        let runner = FakeRunner()
        MachineCommand.runOverrideForTesting = { runner.answer($0) }
        return runner
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var ran: [Ran] { state.withLock { $0.ran } }

    func reply(_ argv: [String], _ stdout: String = "", exitingWith status: Int32 = 0) {
        state.withLock { $0.replies[argv] = .success(Subprocess.Output(status: status, stdout: stdout, stderr: "")) }
    }

    func repo(at root: URL, branch: String = "main") {
        state.withLock { $0.repos[root.standardizedFileURL.path] = branch }
    }

    func forgetRepo(at root: URL) {
        state.withLock { $0.repos[root.standardizedFileURL.path] = nil }
    }

    func fail(_ argv: [String]) {
        state.withLock { $0.replies[argv] = .failure(MachineCommand.NoServer(machine: "air")) }
    }

    func answer(_ invocation: MachineCommand.Invocation) -> Result<Subprocess.Output, Error> {
        state.withLock {
            $0.ran.append(Ran(machine: invocation.machine, argv: invocation.argv, folder: invocation.folder))
            return $0.replies[invocation.argv] ?? Self.git(invocation, repos: $0.repos)
                ?? .success(Subprocess.Output(status: 128, stdout: "", stderr: "fatal: not a git repository"))
        }
    }

    private static func git(_ invocation: MachineCommand.Invocation, repos: [String: String])
        -> Result<Subprocess.Output, Error>?
    {
        guard invocation.argv == factsArgv, let folder = invocation.folder?.standardizedFileURL.path else { return nil }
        let enclosing = repos.keys.filter { folder == $0 || folder.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        guard let root = enclosing, let branch = repos[root] else { return nil }
        let depth = folder.dropFirst(root.count).split(separator: "/").count
        let cdup = String(repeating: "../", count: depth)
        return .success(
            Subprocess.Output(status: 0, stdout: "\(root)/.git\n\(cdup)\n\(root)\n\(sha)\n\(branch)", stderr: ""))
    }
}
