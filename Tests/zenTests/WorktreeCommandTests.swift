import ArgumentParser
import ControlProtocol
import XCTest

@testable import zen

final class WorktreeCommandTests: XCTestCase {
    func test_createParsesItsBranchAndFlags() throws {
        let create = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "create", "feat/x", "--base", "current", "--focus"])
                as? WorktreeCommands.Create)
        XCTAssertEqual(create.branch, "feat/x")
        XCTAssertEqual(create.base, "current")
        XCTAssertTrue(create.focus)

        let existing = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "create", "feat/y", "--existing"]) as? WorktreeCommands.Create)
        XCTAssertTrue(existing.existing)
        XCTAssertNil(existing.base)
    }

    func test_createOpensNothingByDefault_andOpenOrFocusAsksToOpen() throws {
        func open(_ flags: [String]) throws -> Bool? {
            let create = try XCTUnwrap(
                try Zen.parseAsRoot(["worktree", "create", "feat/x"] + flags) as? WorktreeCommands.Create)
            return create.args(in: "/src").open
        }
        XCTAssertEqual(try open([]), false)
        XCTAssertEqual(try open(["--open"]), true)
        XCTAssertEqual(try open(["--focus"]), true)
    }

    func test_createSendsTheDefaultBaseUnlessOneIsGiven_andAnyBranchAsIs() throws {
        func base(_ flags: [String]) throws -> String? {
            let create = try XCTUnwrap(
                try Zen.parseAsRoot(["worktree", "create", "feat/x"] + flags) as? WorktreeCommands.Create)
            return create.args(in: "/src").base
        }
        XCTAssertEqual(try base([]), "default")
        XCTAssertEqual(try base(["--base", "feature/zen-1-lower"]), "feature/zen-1-lower")
    }

    func test_aBaseWithExistingIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["worktree", "create", "feat/x", "--existing", "--base", "current"]), 2)
    }

    func test_removeSendsABranchAsABranch_andAFolderAsAnAbsolutePath() throws {
        let byBranch = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "remove", "feat/x", "--force"]) as? WorktreeCommands.Remove)
        XCTAssertEqual(byBranch.args(in: "/src"), ControlArgs(force: true, branch: "feat/x"))

        let byFolder = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "remove", "../wt", "--workspace", "./app"]) as? WorktreeCommands.Remove)
        XCTAssertEqual(
            byFolder.args(in: "/src/zen"), ControlArgs(workspace: "/src/zen/app", path: "/src/wt", force: false))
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
