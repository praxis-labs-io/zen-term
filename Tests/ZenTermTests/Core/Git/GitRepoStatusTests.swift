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

    func test_refresh_answersASubdirectoryOfARepoWithTheRepoBranch() throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("mono", isDirectory: true))
        let package = repo.appendingPathComponent("apps/rails", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)

        refresh([package])

        XCTAssertEqual(GitRepoStatus.known(package, on: .thisMac), true, "a package inside a monorepo is in a repo")
        XCTAssertEqual(GitRepoStatus.branch(package, on: .thisMac), "main")
        XCTAssertEqual(GitRepoStatus.repoRoot(package, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }

    func test_refresh_refusesAPlainFolderUnderARepoAtHome() throws {
        MachineCommand.homeOverrideForTesting = root
        _ = try GitFixture.makeRepo(at: root)
        let plain = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)

        refresh([plain])

        XCTAssertEqual(GitRepoStatus.known(plain, on: .thisMac), false, "dotfiles at home light up nothing")
        XCTAssertNil(GitRepoStatus.branch(plain, on: .thisMac))
        XCTAssertNil(GitRepoStatus.repoRoot(plain, on: .thisMac))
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

    func test_refreshWorktrees_answersForADirectoryThatIsNotARepo() throws {
        let plain = try makeDir("plain", git: false)

        var listing: WorktreeListing?
        let landed = expectation(description: "the listing lands")
        GitRepoStatus.refreshWorktrees([plain], on: .thisMac) { _, answer in
            listing = answer
            landed.fulfill()
        }
        wait(for: [landed], timeout: 20)

        XCTAssertEqual(listing?.worktrees, [])
        XCTAssertNil(listing?.commonDir)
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

    func test_refreshWorktrees_aSecondCallerDoesNotCancelTheFirstsProbes() throws {
        let dirs = try (1...6).map { try makeDir("first-\($0)", git: false) }
        let other = try makeDir("second", git: false)

        var answered: Set<URL> = []
        let allLanded = expectation(description: "every directory answers")
        allLanded.expectedFulfillmentCount = dirs.count
        GitRepoStatus.refreshWorktrees(dirs, on: .thisMac) { dir, _ in
            answered.insert(dir)
            allLanded.fulfill()
        }
        GitRepoStatus.refreshWorktrees([other], on: .thisMac) { _, _ in }

        wait(for: [allLanded], timeout: 20)
        XCTAssertEqual(answered, Set(dirs.map(\.standardizedFileURL)))
    }

    private func makeDir(_ name: String, git: Bool) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if git { try GitFixture.makeRepo(at: dir) }
        return dir
    }

    private func makeRepo(_ name: String, on branch: String) throws -> URL {
        let dir = try GitFixture.makeRepo(at: root.appendingPathComponent(name, isDirectory: true))
        if branch != "main" { try GitFixture.run(["checkout", "-q", "-b", branch], in: dir) }
        return dir
    }

    private func refresh(_ dirs: [URL]) {
        var landed = 0
        GitRepoStatus.refresh(dirs, on: .thisMac) { landed += 1 }
        waitUntil(landed == dirs.count, "every probe to land")
    }

    func test_known_isNilUntilSomethingProbes() throws {
        let repo = try makeDir("repo", git: true)
        XCTAssertNil(GitRepoStatus.known(repo, on: .thisMac))
    }

    func test_refresh_answersRepoAndPlainDirectories() throws {
        let repo = try makeDir("repo", git: true)
        let plain = try makeDir("plain", git: false)

        refresh([repo, plain])

        XCTAssertEqual(GitRepoStatus.known(repo, on: .thisMac), true)
        XCTAssertEqual(GitRepoStatus.known(plain, on: .thisMac), false)
    }

    func test_refresh_answersTheBranchAlongsideTheRepoAnswer() throws {
        let repo = try makeRepo("repo", on: "feature/zen-450")
        let plain = try makeDir("plain", git: false)

        refresh([repo, plain])

        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature/zen-450")
        XCTAssertNil(GitRepoStatus.branch(plain, on: .thisMac))
    }

    func test_refresh_picksUpASwitchedBranch() throws {
        let repo = try makeRepo("repo", on: "main")
        refresh([repo])
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "main")

        try GitFixture.run(["checkout", "-q", "-b", "side"], in: repo)
        refresh([repo])

        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "side")
    }

    func test_branch_isNilUntilSomethingProbes() throws {
        let repo = try makeRepo("repo", on: "main")
        XCTAssertNil(GitRepoStatus.branch(repo, on: .thisMac))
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

    func test_refreshChurn_answersEvenForDirectoriesWithNoChurn() throws {
        let repo = try makeRepo("repo", on: "main")
        let plain = try makeDir("plain", git: false)
        var landed = 0

        GitRepoStatus.refreshChurn([repo, plain], on: .thisMac) { landed += 1 }

        waitUntil(landed == 2, "an answer for the plain directory too, not just the repo")
        XCTAssertNil(GitRepoStatus.churn(plain, on: .thisMac), "a non-repo has no counts")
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

    func test_refresh_picksUpAFolderThatBecameARepoOnceTheIntervalPasses() throws {
        let clock = ManualClock()
        let originalClock = WindowController.clock
        WindowController.clock = clock
        addTeardownBlock { WindowController.clock = originalClock }
        let dir = try makeDir("later", git: false)
        refresh([dir])
        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), false)

        try GitFixture.run(["init", "-q"], in: dir)
        refresh([dir])
        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), false, "a folder outside a repo waits out the interval")

        clock.advance(by: WindowController.remoteBranchProbeInterval)
        refresh([dir])

        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), true)
    }

    func test_known_matchesRegardlessOfPathSpelling() throws {
        let repo = try makeDir("repo", git: true)
        refresh([repo])

        let unstandardized = repo.appendingPathComponent(".").appendingPathComponent("..")
            .appendingPathComponent("repo", isDirectory: true)
        XCTAssertEqual(GitRepoStatus.known(unstandardized, on: .thisMac), true)
    }

    func test_refresh_answersEachDirectoryOnItsOwn() throws {
        let repo = try makeDir("repo", git: true)
        let plain = try makeDir("plain", git: false)
        var landed = 0

        GitRepoStatus.refresh([repo, plain], on: .thisMac) { landed += 1 }

        waitUntil(landed == 2, "an answer for each directory, not one for the batch")
        XCTAssertEqual(GitRepoStatus.known(repo, on: .thisMac), true)
        XCTAssertEqual(GitRepoStatus.known(plain, on: .thisMac), false)
    }

    func test_repoRoot_walksUpFromASubdirectory_andDeliversOnMain() throws {
        let repo = try makeDir("repo", git: true)
        let nested = repo.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        var resolved: URL??
        var onMain = false
        let landed = expectation(description: "walk landed")
        GitRepoStatus.repoRoot(for: nested, on: .thisMac) {
            resolved = $0
            onMain = Thread.isMainThread
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2)

        XCTAssertEqual(resolved??.standardizedFileURL, repo.standardizedFileURL)
        XCTAssertTrue(onMain, "the completion must land on the main thread")
    }

    func test_repoRoot_nilOutsideARepo() throws {
        let plain = try makeDir("plain", git: false)

        var resolved: URL??
        let landed = expectation(description: "walk landed")
        GitRepoStatus.repoRoot(for: plain, on: .thisMac) {
            resolved = $0
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2)

        XCTAssertNil(try XCTUnwrap(resolved), "a directory with no enclosing .git resolves to nil")
    }
}
