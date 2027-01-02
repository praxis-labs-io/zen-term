import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import zen

// WorktreeStore against real git, one test per git command it runs; WorktreeStoreTests holds the decisions.
nonisolated final class WorktreeStoreGitTests: XCTestCase {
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

    @concurrent
    func test_create_fromABranchNamedDefault() async throws {
        try GitFixture.run(["branch", "default"], in: repo)
        try GitFixture.run(["checkout", "default"], in: repo)
        try GitFixture.write("two\n", to: repo.appendingPathComponent("tracked.txt"))
        try GitFixture.run(["commit", "-am", "second"], in: repo)
        try GitFixture.run(["checkout", "main"], in: repo)
        let expected = try GitFixture.run(["rev-parse", "default"], in: repo)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let create = try XCTUnwrap(
            try Zen.parseAsRoot(["worktree", "create", "from-default", "--base", "default"])
                as? WorktreeCommands.Create)

        let made = try WorktreeStore.make(
            create.request, from: Workspace(title: "Repo", path: repo, tabs: [], env: [:]), repo: repo,
            on: .thisMac)

        XCTAssertEqual(made.worktree.head, expected)
        XCTAssertEqual(
            try String(contentsOf: made.worktree.path.appendingPathComponent("tracked.txt"), encoding: .utf8), "two\n")
    }

    @concurrent
    func test_create_rollbackClearsTheRegistrationSoNoOrphanSurvives() async throws {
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

    @concurrent
    func test_state_leavesOutCommitsATagTheStashOrAnotherWorktreeStillHolds() async throws {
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

    @concurrent
    func test_list_forgetsAWorktreeDeletedInFinder() async throws {
        let worktree = try WorktreeStore.create(branch: "gone", in: repo, on: .thisMac)
        try FileManager.default.removeItem(at: worktree.path)

        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac), [])
        let afterPrune = try GitFixture.run(["worktree", "list", "--porcelain"], in: repo)
        XCTAssertFalse(afterPrune.contains("prunable"), "the record was pruned, not just filtered")
    }
}
