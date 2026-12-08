import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class GitRepoStatusTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        GitRepoStatus.resetForTesting()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-gitstatus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        GitRepoStatus.resetForTesting()
        MachineCommand.homeOverrideForTesting = nil
        GitCommand.Bound.secondsOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_refreshChurn_isNilForAPlainFolderUnderARepoAtHome() throws {
        MachineCommand.homeOverrideForTesting = root
        _ = try GitFixture.makeRepo(at: root)
        let plain = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        try GitFixture.write("loose\n", to: root.appendingPathComponent("untracked.txt"))

        var landed = 0
        GitRepoStatus.refreshChurn([plain], on: .thisMac) { landed += 1 }
        waitUntil(landed == 1, "the probe to land")

        XCTAssertNil(GitRepoStatus.churn(plain, on: .thisMac), "home's churn is not this folder's")
    }

    func test_refreshChurn_countsTheWholeRepoFromASubdirectory() throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("mono", isDirectory: true))
        let package = repo.appendingPathComponent("apps/rails", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try GitFixture.write("loose\n", to: repo.appendingPathComponent("elsewhere.txt"))

        var landed = 0
        GitRepoStatus.refreshChurn([package], on: .thisMac) { landed += 1 }
        waitUntil(landed == 1, "the probe to land")

        XCTAssertEqual(
            GitRepoStatus.churn(package, on: .thisMac)?.untracked, 1, "counts are repo-wide, as git reports them")
    }

    func test_refreshWorktrees_deliversTheCommonDirAndLinkedWorktreesOnMain() throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        try GitFixture.run(
            ["worktree", "add", "-b", "probe", root.appendingPathComponent("wt").path], in: repo)

        var answered: (dir: URL, listing: WorktreeListing)?
        var onMain = false
        let landed = expectation(description: "the listing lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { dir, listing in
            onMain = Thread.isMainThread
            answered = (dir, listing)
            landed.fulfill()
        }
        wait(for: [landed], timeout: 20)

        XCTAssertTrue(onMain, "the cache and the rows are main-thread only")
        XCTAssertEqual(answered?.dir, repo.standardizedFileURL)
        XCTAssertEqual(answered?.listing.worktrees.compactMap(\.branch), ["probe"])
        XCTAssertEqual(answered?.listing.commonDir, WorktreeStore.commonDir(of: repo, on: .thisMac))
    }

    func test_aRemovedWorktree_staysForgottenWhenAProbeThatListedItAnswersLate() throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        let tree = root.appendingPathComponent("wt")
        try GitFixture.run(["worktree", "add", "-b", "probe", tree.path], in: repo)
        let before = try WorktreeStore.list(in: repo, on: .thisMac, pruning: false)
        GitRepoStatus.setWorktreesForTesting(
            WorktreeListing(commonDir: WorktreeStore.commonDir(of: repo, on: .thisMac), worktrees: before), for: repo)

        var late: WorktreeListing?
        let landed = expectation(description: "the older probe lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, listing in
            late = listing
            landed.fulfill()
        }
        GitRepoStatus.forgetWorktree(at: tree, on: .thisMac)
        XCTAssertEqual(GitRepoStatus.worktrees(repo, on: .thisMac)?.worktrees, [])
        wait(for: [landed], timeout: 20)

        XCTAssertEqual(late?.worktrees.compactMap(\.branch), ["probe"], "premise: the probe still lists it")
        XCTAssertEqual(
            GitRepoStatus.worktrees(repo, on: .thisMac)?.worktrees, [], "a removed worktree must not come back")
    }

    func test_aRemovedWorktree_isNotWrittenBackByAFirstProbeStillRunning() throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        let tree = root.appendingPathComponent("wt")
        try GitFixture.run(["worktree", "add", "-b", "probe", tree.path], in: repo)
        XCTAssertNil(GitRepoStatus.worktrees(repo, on: .thisMac), "premise: nothing is remembered for this folder yet")

        var late: WorktreeListing?
        let landed = expectation(description: "the first probe lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, listing in
            late = listing
            landed.fulfill()
        }
        GitRepoStatus.forgetWorktree(at: tree, on: .thisMac)
        wait(for: [landed], timeout: 20)

        XCTAssertEqual(late?.worktrees.compactMap(\.branch), ["probe"], "premise: the probe still lists it")
        XCTAssertNil(
            GitRepoStatus.worktrees(repo, on: .thisMac), "a probe that began before the removal must not remember it")
    }

    func test_refreshChurn_reachesAHealthyRepoBehindAQueueFullOfHungOnes() throws {
        GitCommand.Bound.secondsOverrideForTesting = 1
        let hung = try (0..<4).map { index in
            let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("hung\(index)", isDirectory: true))
            try GitFixture.makeGitHang(in: repo)
            return repo
        }
        let healthy = try GitFixture.makeRepo(at: root.appendingPathComponent("healthy", isDirectory: true))
        try GitFixture.write("loose\n", to: healthy.appendingPathComponent("untracked.txt"))
        var landed = 0

        GitRepoStatus.refreshChurn(hung + [healthy], on: .thisMac) { landed += 1 }

        waitUntil(landed == 5, "every probe to land, hung or not", timeout: 10)
        XCTAssertEqual(GitRepoStatus.churn(healthy, on: .thisMac)?.untracked, 1)
        for repo in hung { XCTAssertNil(GitRepoStatus.churn(repo, on: .thisMac), "a timed out probe has no counts") }
    }

    func test_refreshChurn_clearsCountsWhenAProbeStopsAnswering() throws {
        let repo = root.appendingPathComponent("real-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        _ = GitCommand.run(["init", "-q"], in: repo, on: .thisMac)
        try Data("loose\n".utf8).write(to: repo.appendingPathComponent("untracked.txt"))

        var landed = 0
        GitRepoStatus.refreshChurn([repo], on: .thisMac) { landed += 1 }
        waitUntil(landed == 1, "the first probe to land")
        XCTAssertEqual(GitRepoStatus.churn(repo, on: .thisMac)?.untracked, 1)

        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git"))
        GitRepoStatus.refreshChurn([repo], on: .thisMac) { landed += 1 }
        waitUntil(landed == 2, "the second probe to land")

        XCTAssertNil(GitRepoStatus.churn(repo, on: .thisMac), "the stale count must not survive")
    }

}
