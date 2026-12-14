import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeStore against real git, one test per git command it runs; WorktreeStoreTests holds the decisions.
@MainActor
final class WorktreeStoreGitTests: XCTestCase {
    private var root: URL!
    private var repo: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("worktree-store-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.appendingPathComponent("worktrees", isDirectory: true)
        repo = try GitFixture.makeRepoWithOrigin(under: root)
    }

    override func tearDownWithError() throws {
        WorktreeStore.rootOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_create_landsOnANewBranchOffTheRemoteDefault() throws {
        try GitFixture.run(["checkout", "-q", "-b", "trunk"], in: repo)
        try GitFixture.write("trunk\n", to: repo.appendingPathComponent("tracked.txt"))
        try GitFixture.run(["commit", "-qam", "on trunk"], in: repo)
        try GitFixture.run(["push", "-q", "-u", "origin", "trunk"], in: repo)
        try GitFixture.run(["remote", "set-head", "origin", "trunk"], in: repo)
        try GitFixture.run(["checkout", "-q", "-b", "side"], in: repo)
        try GitFixture.write("side\n", to: repo.appendingPathComponent("tracked.txt"))
        try GitFixture.run(["commit", "-qam", "on side"], in: repo)

        let worktree = try WorktreeStore.create(branch: "fresh", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.branch, "fresh")
        XCTAssertEqual(
            worktree.head, try GitFixture.run(["rev-parse", "origin/trunk"], in: repo),
            "cut from origin/HEAD, not origin/main and not the checkout's own branch")
        XCTAssertEqual(
            try String(
                contentsOf: worktree.path.appendingPathComponent("tracked.txt"), encoding: .utf8),
            "trunk\n")
    }

    func test_createExisting_movesACleanMainCheckoutToTheDefaultBranch() throws {
        try GitFixture.run(["checkout", "-q", "-b", "busy"], in: repo)
        try GitFixture.write("committed\n", to: repo.appendingPathComponent("tracked.txt"))
        try GitFixture.run(["commit", "-qam", "on busy"], in: repo)

        let worktree = try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.branch, "busy")
        XCTAssertEqual(
            try GitFixture.run(["rev-parse", "--abbrev-ref", "HEAD"], in: repo), "main",
            "the main checkout moved to the default branch, not a detached origin/main")
    }

    func test_create_rollbackClearsTheRegistrationSoNoOrphanSurvives() throws {
        let hook = repo.appendingPathComponent(".git/hooks/post-checkout")
        try GitFixture.write("#!/bin/sh\nexit 1\n", to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "hooked", in: repo, on: .thisMac))

        XCTAssertEqual(try GitFixture.branches(in: repo), ["main"], "no orphaned branch")
        XCTAssertFalse(
            GitFixture.exists(repo.appendingPathComponent(".git/worktrees/hooked")),
            "no stale admin entry")
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac), [])
    }

    func test_remove_deletesAWorktreeHoldingUntrackedFiles() throws {
        let worktree = try WorktreeStore.create(branch: "doomed", in: repo, on: .thisMac)
        try GitFixture.write("local\n", to: worktree.path.appendingPathComponent(".env"))
        try GitFixture.write("edit\n", to: worktree.path.appendingPathComponent("tracked.txt"))

        try WorktreeStore.remove(worktree, in: repo, on: .thisMac)

        XCTAssertFalse(GitFixture.exists(worktree.path))
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac), [])
    }

    func test_state_leavesOutCommitsATagTheStashOrAnotherWorktreeStillHolds() throws {
        let detached = root.appendingPathComponent("detached", isDirectory: true)
        try GitFixture.run(["worktree", "add", "--detach", detached.path], in: repo)
        let worktree = Worktree(path: detached, branch: nil, head: "", isLocked: false)
        for message in ["second", "third"] {
            try GitFixture.write("\(message)\n", to: detached.appendingPathComponent("tracked.txt"))
            try GitFixture.run(["commit", "-qam", message], in: detached)
        }

        try GitFixture.run(["tag", "held", "HEAD~1"], in: detached)
        XCTAssertEqual(WorktreeStore.state(worktree, on: .thisMac)?.lostCommits, 1, "the tag holds the older commit")
        try GitFixture.run(["tag", "-d", "held"], in: detached)

        try GitFixture.write("stashed\n", to: detached.appendingPathComponent("tracked.txt"))
        try GitFixture.run(["stash"], in: detached)
        XCTAssertEqual(WorktreeStore.state(worktree, on: .thisMac)?.lostCommits, 0, "the stash sits on HEAD")
        try GitFixture.run(["stash", "drop"], in: detached)

        let other = root.appendingPathComponent("other", isDirectory: true)
        try GitFixture.run(["worktree", "add", "--detach", other.path, "HEAD"], in: detached)
        XCTAssertEqual(
            WorktreeStore.state(worktree, on: .thisMac)?.lostCommits, 0, "another worktree's HEAD holds them")
    }

    func test_state_listsEveryFileInAnUntrackedDirectory() throws {
        let worktree = try WorktreeStore.create(branch: "untracked-dir", in: repo, on: .thisMac)
        let nested = worktree.path.appendingPathComponent("scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] {
            try GitFixture.write("x\n", to: nested.appendingPathComponent(name))
        }

        let state = try XCTUnwrap(WorktreeStore.state(worktree, on: .thisMac))

        XCTAssertEqual(state.files.map(\.path).sorted(), ["scratch/a.txt", "scratch/b.txt", "scratch/c.txt"])
    }

    func test_list_forgetsAWorktreeDeletedInFinder() throws {
        let worktree = try WorktreeStore.create(branch: "gone", in: repo, on: .thisMac)
        try FileManager.default.removeItem(at: worktree.path)

        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac), [])
        let afterPrune = try GitFixture.run(["worktree", "list", "--porcelain"], in: repo)
        XCTAssertFalse(afterPrune.contains("prunable"), "the record was pruned, not just filtered")
    }

    func test_commonDir_isTheSameForACheckoutAndItsWorktree() throws {
        let worktree = try WorktreeStore.create(branch: "feature", in: repo, on: .thisMac)

        XCTAssertEqual(
            WorktreeStore.commonDir(of: repo, on: .thisMac), WorktreeStore.commonDir(of: worktree.path, on: .thisMac))
        XCTAssertEqual(
            WorktreeStore.commonDir(of: repo, on: .thisMac),
            repo.appendingPathComponent(".git").resolvingSymlinksInPath().standardizedFileURL)
    }

    func test_createOptions_nameTheRefsAndTheBranchesAlreadyTaken() throws {
        try GitFixture.run(["checkout", "-q", "-b", "side"], in: repo)

        let options = WorktreeStore.createOptions(in: repo, on: .thisMac)

        XCTAssertEqual(options.currentBranch, "side")
        XCTAssertEqual(options.defaultBase, "origin/main")
        XCTAssertTrue(options.branches.contains("side"))
        XCTAssertTrue(options.branches.contains("main"))
    }
}
