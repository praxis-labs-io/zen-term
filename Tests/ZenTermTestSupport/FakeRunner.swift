import Foundation
import WorktreeKit
import os

#if DEBUG
    // Answers MachineCommand from canned replies keyed by argv, or as git in a repo a test names, and records what ran where.
    public nonisolated struct Ran: Equatable, Sendable {
        public let machine: Machine
        public let argv: [String]
        public let folder: URL?

        public init(machine: Machine, argv: [String], folder: URL?) {
            self.machine = machine
            self.argv = argv
            self.folder = folder
        }
    }

    public nonisolated final class FakeRunner: Sendable {
        private struct State {
            var replies: [[String]: Result<Subprocess.Output, Error>] = [
                ["xcode-select", "-p"]: .success(Subprocess.Output(status: 0, stdout: "/Library/Developer", stderr: ""))
            ]
            var ran: [Ran] = []
            var repos: [String: String] = [:]
            var holds: [[String]: Hold] = [:]
            var folderReplies: [FolderReply: Result<Subprocess.Output, Error>] = [:]
            var scripts: [String: @Sendable ([String]) -> Result<Subprocess.Output, Error>] = [:]
        }

        private struct FolderReply: Hashable {
            let argv: [String]
            let folder: String
        }

        // Keeps the next call to an argv in flight until the test releases it.
        public final class Hold: Sendable {
            private let arrived = OSAllocatedUnfairLock(initialState: false)
            private let gate = DispatchSemaphore(value: 0)

            public var isWaiting: Bool { arrived.withLock { $0 } }

            public func release() { gate.signal() }

            // A hang guard, not a budget: a test that fails before its release frees the probe's queue slot.
            fileprivate func wait() {
                arrived.withLock { $0 = true }
                _ = gate.wait(timeout: .now() + 30)
            }
        }

        public static let factsArgv = [
            "git", "rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel", "HEAD", "--abbrev-ref", "HEAD",
        ]
        private static let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"

        // Starts answering every MachineCommand; the test's tearDown clears runOverrideForTesting.
        public static func install() -> FakeRunner {
            let runner = FakeRunner()
            MachineCommand.runOverrideForTesting = { runner.answer($0) }
            return runner
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        public init() {}

        public var ran: [Ran] { state.withLock { $0.ran } }

        public func reply(_ argv: [String], _ stdout: String = "", exitingWith status: Int32 = 0) {
            state.withLock {
                $0.replies[argv] = .success(Subprocess.Output(status: status, stdout: stdout, stderr: ""))
            }
        }

        public func reply(_ argv: [String], _ stdout: String = "", in folder: URL) {
            state.withLock {
                $0.folderReplies[FolderReply(argv: argv, folder: folder.standardizedFileURL.path)] = .success(
                    Subprocess.Output(status: 0, stdout: stdout, stderr: ""))
            }
        }

        public func repo(at root: URL, branch: String = "main") {
            state.withLock { $0.repos[root.standardizedFileURL.path] = branch }
        }

        public func forgetRepo(at root: URL) {
            state.withLock { $0.repos[root.standardizedFileURL.path] = nil }
        }

        public func hold(_ argv: [String]) -> Hold {
            let hold = Hold()
            state.withLock { $0.holds[argv] = hold }
            return hold
        }

        // Answers `sh -c <script> sh <args>` from the args, for a script whose answer depends on every path it is given.
        public func answerScript(
            _ script: String, _ answer: @escaping @Sendable ([String]) -> Result<Subprocess.Output, Error>
        ) {
            state.withLock { $0.scripts[script] = answer }
        }

        public func fail(_ argv: [String], with error: Error = MachineCommand.NoServer(machine: "air")) {
            state.withLock { $0.replies[argv] = .failure(error) }
        }

        public func fail(_ argv: [String], in folder: URL, with error: Error = MachineCommand.NoServer(machine: "air"))
        {
            state.withLock {
                $0.folderReplies[FolderReply(argv: argv, folder: folder.standardizedFileURL.path)] = .failure(error)
            }
        }

        public func answer(_ invocation: MachineCommand.Invocation) -> Result<Subprocess.Output, Error> {
            let invocation = Self.startingInFolder(invocation)
            let (answer, hold) = state.withLock { state -> (Result<Subprocess.Output, Error>, Hold?) in
                state.ran.append(Ran(machine: invocation.machine, argv: invocation.argv, folder: invocation.folder))
                let asked = FolderReply(
                    argv: invocation.argv, folder: invocation.folder?.standardizedFileURL.path ?? "")
                if let script = Self.script(invocation.argv, in: state.scripts) {
                    return (script, nil)
                }
                let answer =
                    state.folderReplies[asked] ?? state.replies[invocation.argv] ?? Self.git(
                        invocation, repos: state.repos)
                    ?? .success(Subprocess.Output(status: 128, stdout: "", stderr: "fatal: not a git repository"))
                return (answer, state.holds.removeValue(forKey: invocation.argv))
            }
            hold?.wait()
            return answer
        }

        // `env LC_ALL=C git -C <folder>` reads as git run in that folder, so a test names a command the same either way.
        private static func startingInFolder(_ invocation: MachineCommand.Invocation) -> MachineCommand.Invocation {
            var argv = invocation.argv
            if argv.starts(with: GitCommand.inCLocale) { argv.removeFirst(GitCommand.inCLocale.count) }
            var folder = invocation.folder
            if argv.count > 2, argv[0] == "git", argv[1] == "-C" {
                folder = URL(fileURLWithPath: argv[2], isDirectory: true)
                argv.removeSubrange(1...2)
            }
            return MachineCommand.Invocation(
                machine: invocation.machine, argv: argv, folder: folder, timeout: invocation.timeout)
        }

        private static func script(
            _ argv: [String], in scripts: [String: @Sendable ([String]) -> Result<Subprocess.Output, Error>]
        ) -> Result<Subprocess.Output, Error>? {
            guard argv.count >= 4, argv[0] == "sh", argv[1] == "-c", let answer = scripts[argv[2]] else { return nil }
            return answer(Array(argv.dropFirst(4)))
        }

        private static func git(_ invocation: MachineCommand.Invocation, repos: [String: String])
            -> Result<Subprocess.Output, Error>?
        {
            guard invocation.argv == factsArgv, let folder = invocation.folder?.standardizedFileURL.path else {
                return nil
            }
            let enclosing = repos.keys.filter { folder == $0 || folder.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            guard let root = enclosing, let branch = repos[root] else { return nil }
            let depth = folder.dropFirst(root.count).split(separator: "/").count
            let cdup = String(repeating: "../", count: depth)
            return .success(
                Subprocess.Output(status: 0, stdout: "\(root)/.git\n\(cdup)\n\(root)\n\(sha)\n\(branch)", stderr: ""))
        }
    }
#endif
