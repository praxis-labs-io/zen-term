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

        let code = await Zen.exitCode(
            running: ["worktree", "create", "feat/x", "--open", "--socket", Zen.unreachableSocket])

        XCTAssertEqual(code, 3)
        XCTAssertEqual(git.ran, [])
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
