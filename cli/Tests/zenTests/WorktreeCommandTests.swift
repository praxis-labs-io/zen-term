import ArgumentParser
import ControlProtocol
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class WorktreeCommandTests: XCTestCase {
    func test_createParsesItsBranchAndFlags() throws {
        let create = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "create", "feat/x", "--current", "--focus"])
                as? WorktreeCommands.Create)
        XCTAssertEqual(create.branch, "feat/x")
        XCTAssertTrue(create.current)
        XCTAssertTrue(create.focus)

        let existing = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "create", "feat/y", "--existing"]) as? WorktreeCommands.Create)
        XCTAssertTrue(existing.existing)
        XCTAssertNil(existing.base)
    }

    func test_createAsksForTheDefaultBaseUnlessOneIsGiven_andAnyBranchAsIs() throws {
        func request(_ flags: [String]) throws -> WorktreeStore.Request {
            try XCTUnwrap(try Zen.parseAsRoot(["worktree", "create", "feat/x"] + flags) as? WorktreeCommands.Create)
                .request
        }
        XCTAssertEqual(try request([]), .newBranch("feat/x", .defaultBranch))
        XCTAssertEqual(try request(["--current"]), .newBranch("feat/x", .currentCheckout))
        XCTAssertEqual(try request(["--base", "default"]), .newBranch("feat/x", .ref("default")))
        XCTAssertEqual(try request(["--base", "current"]), .newBranch("feat/x", .ref("current")))
        XCTAssertEqual(
            try request(["--base", "feature/zen-1-lower"]), .newBranch("feat/x", .ref("feature/zen-1-lower")))
        XCTAssertEqual(try request(["--existing"]), .existingBranch("feat/x"))
    }

    func test_baseChoicesAreMutuallyExclusive() {
        XCTAssertEqual(
            Zen.exitCode(parsing: ["worktree", "create", "feat/x", "--existing", "--base", "current"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["worktree", "create", "feat/x", "--existing", "--current"]), 2)
        XCTAssertEqual(
            Zen.exitCode(parsing: ["worktree", "create", "feat/x", "--base", "main", "--current"]), 2)
    }

    func test_removeNamesABranchAsAName_andAFolderAsAnAbsolutePath() {
        XCTAssertEqual(WorktreeVerbs.Target("feat/x", in: "/src"), .name("feat/x"))
        XCTAssertEqual(WorktreeVerbs.Target("../wt", in: "/src/zen"), .path("/src/wt"))
        XCTAssertEqual(WorktreeVerbs.Target("/abs/wt", in: "/src"), .path("/abs/wt"))
    }

    func test_openWithNoAppExitsThree_beforeRunningGit() async {
        let git = FakeRunner.install()
        defer { MachineCommand.runOverrideForTesting = nil }

        for verb in [["create", "feat/x", "--open"], ["open", "feat/x"]] {
            let code = await Zen.exitCode(running: ["worktree"] + verb + ["--socket", Zen.unreachableSocket])
            XCTAssertEqual(code, 3, verb[0])
        }
        XCTAssertEqual(git.ran, [])
    }

    func test_openParsesItsWorktreeWorkspaceAndFocus() throws {
        let plain = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "open", "feat/x"]) as? WorktreeCommands.Open)
        XCTAssertEqual(plain.worktree, "feat/x")
        XCTAssertNil(plain.workspace)
        XCTAssertFalse(plain.focus)

        let focused = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "open", "../wt", "--workspace", "Repo", "--focus"])
                as? WorktreeCommands.Open)
        XCTAssertEqual(focused.workspace, "Repo")
        XCTAssertTrue(focused.focus)
    }

    func test_showSendsTheWorktreeItsWorkspaceAndTheFocusAsked_andTheAnswerHasNoCarry() throws {
        let entry = Workspace(title: "Repo", path: URL(fileURLWithPath: "/src/repo"), tabs: [], env: [:])
        let found = Worktree(
            path: URL(fileURLWithPath: "/wt/feat-x"), branch: "feat/x", head: "2222222", isLocked: false)
        let answer = WorkspaceResult(
            window: "w1",
            workspace: ListResult.Workspace(
                title: "Repo: feat-x", folder: "/wt/feat-x", configured: true,
                worktree: .init(name: "feat-x", parent: "/src/repo"), active: false, tabs: []))

        for focus in [false, true] {
            var sockets: [Int32] = [-1, -1]
            XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets), 0)
            let (near, far) = (sockets[0], sockets[1])
            defer { close(far) }
            XCTAssertTrue(UnixSocket.writeAll(try answer.responseLine(id: 1), to: far))

            let shown = try WorktreeCommands.show(
                found, of: entry, focus: focus, in: ControlClient(path: "", caller: nil, connect: { _ in near }))

            var sent = [UInt8](repeating: 0, count: 4096)
            let count = read(far, &sent, sent.count)
            let request = try ControlRequest.decode(Data(sent.prefix(count)).dropLast()).get()
            XCTAssertEqual(request.cmd, .worktreeOpen)
            XCTAssertEqual(request.args, ControlArgs(workspace: "/src/repo", path: "/wt/feat-x", focus: focus))
            let printed = try JSONEncoder().encode(WorktreeCommands.result(found, shown: shown))
            let wire = try XCTUnwrap(try JSONSerialization.jsonObject(with: printed) as? [String: Any])
            XCTAssertEqual(Set(wire.keys), ["path", "window", "workspace"])
            XCTAssertEqual(wire["path"] as? String, "/wt/feat-x")
        }
    }

    func test_aWorktreeLeftClosedAnswersItsPathAndTheCarryItLost_andNothingElse() throws {
        let worktree = Worktree(
            path: URL(fileURLWithPath: "/wt/feat-x"), branch: "feat/x",
            head: "2222222222222222222222222222222222222222",
            isLocked: false)
        let carry = CarryReport(
            carried: [".env"],
            skipped: [.init(name: ".npmrc", reason: .tracked), .init(name: ".tool-versions", reason: .notThere)])

        let made = WorktreeCommands.result(
            WorktreeStore.Made(worktree: worktree, repoRoot: nil, carry: carry), shown: nil)

        XCTAssertEqual(made.path, "/wt/feat-x")
        XCTAssertEqual(
            made.carry,
            WorktreeResult.Carry(carried: [".env"], skipped: [.init(name: ".npmrc", reason: "is tracked by git")]))
        let wire = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
        XCTAssertEqual(Set(wire.keys), ["path", "carry"])
    }

    func test_aRemovalRefusalListsTheFilesItWouldLose_thenWhatItWouldStop() {
        let refusal = ControlError(
            .refused, "Removing feat/x would stop npm run dev and lose 2 uncommitted files.",
            details: .init(
                panes: [.init(token: 31, drawer: nil, title: "npm run dev", cwd: "/wt", busy: true, agent: nil)],
                floats: [], closesWindow: false, files: ["notes.txt", "src/a.swift"], lostCommits: 0))

        XCTAssertEqual(
            ControlClient.describe(refusal),
            """
            Removing feat/x would stop npm run dev and lose 2 uncommitted files. (refused)
              notes.txt
              src/a.swift
              31  npm run dev  /wt
            Pass --force to go ahead.
            """)
    }
}
