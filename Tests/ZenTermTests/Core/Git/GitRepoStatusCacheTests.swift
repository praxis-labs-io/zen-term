import WorktreeKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm
@testable import ZenTermAppTestSupport

// GitRepoStatus's own caching and routing, on a stand-in git; GitRepoStatusTests keeps what git itself answers.
final class GitRepoStatusCacheTests: XCTestCase {
    private var root: URL!
    private var runner: FakeRunner!

    override func setUpWithError() throws {
        try super.setUpWithError()
        GitRepoStatus.resetForTesting()
        runner = FakeRunner.install()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-gitcache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        MachineCommand.homeOverrideForTesting = nil
        GitRepoStatus.gitEntryWalkOverrideForTesting.withLock { $0 = .init() }
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeDir(_ name: String, git: Bool) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if git { runner.repo(at: dir) }
        return dir
    }

    private func makeRepo(_ name: String, on branch: String) throws -> URL {
        let dir = try makeDir(name, git: false)
        runner.repo(at: dir, branch: branch)
        return dir
    }

    private func refresh(_ dirs: [URL], on machine: Machine = .thisMac) {
        var landed = 0
        GitRepoStatus.refresh(dirs, on: machine) { landed += 1 }
        waitUntil(landed == dirs.count, "every probe to land")
    }

    func test_refresh_answersASubdirectoryOfARepoWithTheRepoBranch() throws {
        let repo = try makeDir("mono", git: true)
        let package = repo.appendingPathComponent("apps/rails", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)

        refresh([package])

        XCTAssertEqual(GitRepoStatus.known(package, on: .thisMac), true, "a package inside a monorepo is in a repo")
        XCTAssertEqual(GitRepoStatus.branch(package, on: .thisMac), "main")
        XCTAssertEqual(GitRepoStatus.repoRoot(package, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }

    func test_refresh_refusesAPlainFolderUnderARepoAtHome() throws {
        MachineCommand.homeOverrideForTesting = root
        runner.repo(at: root)
        let plain = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)

        refresh([plain])

        XCTAssertEqual(GitRepoStatus.known(plain, on: .thisMac), false, "dotfiles at home light up nothing")
        XCTAssertNil(GitRepoStatus.branch(plain, on: .thisMac))
        XCTAssertNil(GitRepoStatus.repoRoot(plain, on: .thisMac))
    }

    func test_refreshWorktrees_answersForADirectoryThatIsNotARepo() throws {
        let plain = try makeDir("plain", git: false)

        var listing: WorktreeListing?
        let landed = expectation(description: "the listing lands")
        GitRepoStatus.refreshWorktrees([plain], on: .thisMac) { _, answer in
            listing = try? answer.get()
            landed.fulfill()
        }
        wait(for: [landed], timeout: 20)

        XCTAssertEqual(listing?.worktrees, [])
        XCTAssertNil(listing?.commonDir)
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

        runner.repo(at: repo, branch: "side")
        refresh([repo])

        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "side")
    }

    func test_branch_isNilUntilSomethingProbes() throws {
        let repo = try makeRepo("repo", on: "main")
        XCTAssertNil(GitRepoStatus.branch(repo, on: .thisMac))
    }

    func test_refreshChurn_answersEvenForDirectoriesWithNoChurn() throws {
        let repo = try makeRepo("repo", on: "main")
        let plain = try makeDir("plain", git: false)
        var landed = 0

        GitRepoStatus.refreshChurn([repo, plain], on: .thisMac) { landed += 1 }

        waitUntil(landed == 2, "an answer for the plain directory too, not just the repo")
        XCTAssertNil(GitRepoStatus.churn(plain, on: .thisMac), "a non-repo has no counts")
    }

    private func useManualClock() -> ManualClock {
        let clock = ManualClock()
        let originalClock = WindowController.clock
        WindowController.clock = clock
        addTeardownBlock { WindowController.clock = originalClock }
        return clock
    }

    func test_refresh_picksUpAFolderOnAnotherMachineThatBecameARepoOnceTheIntervalPasses() throws {
        let clock = useManualClock()
        let air = Machine.remote("air")
        let dir = try makeDir("later", git: false)
        refresh([dir], on: air)
        XCTAssertEqual(GitRepoStatus.known(dir, on: air), false)

        runner.repo(at: dir)
        refresh([dir], on: air)
        XCTAssertEqual(GitRepoStatus.known(dir, on: air), false, "a folder elsewhere waits out the interval")

        clock.advance(by: WindowController.remoteBranchProbeInterval)
        refresh([dir], on: air)

        XCTAssertEqual(GitRepoStatus.known(dir, on: air), true)
    }

    func test_refresh_picksUpAFolderOnThisMacThatBecameARepo_atOnce() throws {
        _ = useManualClock()
        let dir = try makeDir("later", git: false)
        refresh([dir])
        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), false)

        runner.repo(at: dir, branch: "main")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: false)
        refresh([dir])

        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), true, "git init waited out the interval")
        XCTAssertEqual(GitRepoStatus.branch(dir, on: .thisMac), "main")
    }

    func test_refresh_seesAGitInitAboveASymlinkedFolder_atOnce() throws {
        _ = useManualClock()
        let src = root.appendingPathComponent("projects/app/src", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let shortcut = root.appendingPathComponent("shortcut", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: shortcut, withDestinationURL: src)
        refresh([shortcut])
        XCTAssertEqual(GitRepoStatus.known(shortcut, on: .thisMac), false)

        runner.repo(at: shortcut)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("projects/app/.git", isDirectory: true), withIntermediateDirectories: false)
        refresh([shortcut])

        XCTAssertEqual(GitRepoStatus.known(shortcut, on: .thisMac), true, "git init above the link's target was missed")
    }

    func test_refresh_runsGit_whenTheGitEntryWalkStalls_andStartsNoSecondWalk() throws {
        _ = useManualClock()
        let stalled = DispatchSemaphore(value: 0)
        addTeardownBlock { stalled.signal() }
        let walks = OSAllocatedUnfairLock(initialState: 0)
        GitRepoStatus.gitEntryWalkOverrideForTesting.withLock {
            $0.deadline = 0
            $0.find = { _ in
                walks.withLock { $0 += 1 }
                stalled.wait()
                return nil
            }
        }
        let dir = try makeDir("mount", git: false)

        refresh([dir])
        XCTAssertEqual(GitRepoStatus.known(dir, on: .thisMac), false, "the stalled walk held the probe")
        refresh([dir])

        XCTAssertEqual(walks.withLock { $0 }, 1, "a second walk joined the stuck one")
    }

    func test_refreshWorktrees_startsNoGit_onceItsTokenIsCancelled() throws {
        GitCommand.forgetAvailabilityForTesting()
        addTeardownBlock { GitCommand.forgetAvailabilityForTesting() }
        let availabilityArgv = ["xcode-select", "-p"]
        let availability = runner.hold(availabilityArgv)
        addTeardownBlock { availability.release() }
        let repo = try makeDir("listed", git: true)

        let token = GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, _ in }
        waitUntil(availability.isWaiting, "the listing to wait on the git availability check")
        token.cancel()
        availability.release()
        waitUntil(token.isSettledForTesting, "the cancelled listing to finish")

        let gitRuns = runner.ran.filter { $0.argv != availabilityArgv }
        XCTAssertEqual(gitRuns.map(\.argv), [], "a cancelled listing started git")
    }

    func test_refreshWorktrees_cachesNoListing_whenItsTokenIsCancelledBetweenItsGitRuns() throws {
        let repo = try makeDir("closing", git: true)
        let probe = runner.hold(FakeRunner.factsArgv)
        addTeardownBlock { probe.release() }

        let token = GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, _ in }
        waitUntil(probe.isWaiting, "the listing's repo check to start")
        token.cancel()
        probe.release()
        waitUntil(token.isSettledForTesting, "the cancelled listing to finish")
        let drained = expectation(description: "the main queue to run what the listing queued")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)

        XCTAssertNil(GitRepoStatus.worktrees(repo, on: .thisMac), "a cancelled listing cached an empty one")
    }

    func test_refresh_walksAgain_afterAProbeCancelledBeforeItStarted() throws {
        let walks = OSAllocatedUnfairLock(initialState: 0)
        GitRepoStatus.gitEntryWalkOverrideForTesting.withLock {
            $0.find = { _ in
                walks.withLock { $0 += 1 }
                return nil
            }
        }
        let dir = try makeDir("cancelled", git: false)
        GitRepoStatus.suspendProbesForTesting(true)
        addTeardownBlock { GitRepoStatus.suspendProbesForTesting(false) }

        let token = GitRepoStatus.refresh([dir], on: .thisMac) {}
        token.cancel()
        GitRepoStatus.suspendProbesForTesting(false)
        waitUntil(!GitRepoStatus.walksGitEntryForTesting(dir), "the cancelled probe to give up its walk")
        refresh([dir])

        XCTAssertEqual(walks.withLock { $0 }, 1, "the folder never walked again after a cancelled probe")
    }

    func test_refresh_runsNoGit_forAnUnchangedFolderOnThisMacOutsideARepo() throws {
        let clock = useManualClock()
        let dir = try makeDir("plain", git: false)
        refresh([dir])
        let probes = runner.ran.count

        refresh([dir])
        XCTAssertEqual(runner.ran.count, probes, "a folder with no new .git ran git again before the interval")

        clock.advance(by: WindowController.remoteBranchProbeInterval)
        refresh([dir])
        XCTAssertGreaterThan(runner.ran.count, probes)
    }

    func test_refresh_waitsOutTheInterval_afterAFailedProbeOnThisMac() throws {
        let clock = useManualClock()
        let dir = try makeDir("hung", git: false)
        runner.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())
        refresh([dir])
        let probes = runner.ran.count

        refresh([dir])
        XCTAssertEqual(runner.ran.count, probes, "a failed probe ran git again before the interval")

        clock.advance(by: WindowController.remoteBranchProbeInterval)
        refresh([dir])

        XCTAssertGreaterThan(runner.ran.count, probes)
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

    private func refreshChurn(_ dirs: [URL]) {
        var landed = 0
        GitRepoStatus.refreshChurn(dirs, on: .thisMac) { landed += 1 }
        waitUntil(landed == dirs.count, "every churn probe to land")
    }

    func test_probe_walksUpFromASubdirectory_andDeliversOnMain() throws {
        let repo = try makeDir("repo", git: true)
        let nested = repo.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        var resolved: GitRepo.Probe?
        var onMain = false
        let landed = expectation(description: "walk landed")
        _ = GitRepoStatus.probe(nested, on: .thisMac) {
            resolved = $0
            onMain = Thread.isMainThread
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2)

        XCTAssertEqual(resolved?.facts?.root.standardizedFileURL, repo.standardizedFileURL)
        XCTAssertTrue(onMain, "the completion must land on the main thread")
    }

    func test_probe_readsAPlainFolderAsNotARepo() throws {
        let plain = try makeDir("plain", git: false)

        var resolved: GitRepo.Probe?
        let landed = expectation(description: "walk landed")
        _ = GitRepoStatus.probe(plain, on: .thisMac) {
            resolved = $0
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2)

        guard case .notARepo = try XCTUnwrap(resolved) else {
            return XCTFail("a directory with no enclosing .git read as \(String(describing: resolved))")
        }
    }

    func test_refresh_keepsTheLastKnownRepo_whenGitTimesOut() throws {
        let repo = try makeRepo("repo", on: "feature")
        refresh([repo])
        runner.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())

        refresh([repo])

        XCTAssertEqual(GitRepoStatus.known(repo, on: .thisMac), true, "a timeout read as no repository")
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature")
        XCTAssertEqual(GitRepoStatus.repoRoot(repo, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }

    func test_refresh_keepsTheLastKnownRepo_whenTheServerIsMissing() throws {
        let repo = try makeRepo("repo", on: "feature")
        refresh([repo])
        runner.fail(FakeRunner.factsArgv)

        refresh([repo])

        XCTAssertEqual(GitRepoStatus.known(repo, on: .thisMac), true, "a missing server read as no repository")
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature")
    }

    func test_refresh_leavesAFolderUnknown_whenItsFirstProbeFails() throws {
        let repo = try makeRepo("repo", on: "feature")
        runner.fail(FakeRunner.factsArgv)

        refresh([repo])

        XCTAssertNil(GitRepoStatus.known(repo, on: .thisMac), "a failure read as a folder outside a repo")
    }

    func test_refreshChurn_keepsTheLastChurn_whenGitFails() throws {
        let repo = try makeRepo("repo", on: "feature")
        runner.reply(["git", "--no-optional-locks", "status", "--porcelain=v2", "--branch"], "? untracked.txt")
        refreshChurn([repo])
        let churn = try XCTUnwrap(GitRepoStatus.churn(repo, on: .thisMac))
        runner.fail(FakeRunner.factsArgv)

        refreshChurn([repo])

        XCTAssertEqual(GitRepoStatus.churn(repo, on: .thisMac), churn, "a failure cleared the change counts")
    }

    func test_refresh_waitsOutTheInterval_afterAFailedProbeOfAKnownRepo() throws {
        let clock = ManualClock()
        let originalClock = WindowController.clock
        WindowController.clock = clock
        addTeardownBlock { WindowController.clock = originalClock }
        let repo = try makeRepo("repo", on: "feature")
        refresh([repo])
        runner.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())
        refresh([repo])
        let probes = runner.ran.count

        refresh([repo])
        XCTAssertEqual(runner.ran.count, probes, "a failed probe ran git again before the interval")

        clock.advance(by: WindowController.remoteBranchProbeInterval)
        refresh([repo])
        XCTAssertGreaterThan(runner.ran.count, probes)
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature")
    }

    func test_refresh_startsTheIntervalWhenAFailedProbeEnds_notWhenItStarts() throws {
        let clock = ManualClock()
        let originalClock = WindowController.clock
        WindowController.clock = clock
        addTeardownBlock { WindowController.clock = originalClock }
        let dir = try makeDir("hung", git: false)
        runner.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())
        let held = runner.hold(FakeRunner.factsArgv)
        var landed = false
        GitRepoStatus.refresh([dir], on: .remote("air")) { landed = true }
        waitUntil(held.isWaiting, "the probe to reach git")
        clock.advance(by: WindowController.remoteBranchProbeInterval)
        held.release()
        waitUntil(landed, "the failure to land")
        let probes = runner.ran.count

        refresh([dir], on: .remote("air"))

        XCTAssertEqual(runner.ran.count, probes, "a probe slower than the interval ran git again at once")
    }

    func test_refresh_forgetsARepo_thatGitSaysIsGone() throws {
        let repo = try makeRepo("repo", on: "feature")
        refresh([repo])
        runner.forgetRepo(at: repo)

        refresh([repo])

        XCTAssertEqual(GitRepoStatus.known(repo, on: .thisMac), false)
        XCTAssertNil(GitRepoStatus.branch(repo, on: .thisMac))
    }

    func test_refreshWorktrees_reportsAFailedFirstRead_andRemembersNothing() throws {
        let repo = try makeDir("repo", git: true)
        runner.fail(["git", "worktree", "list", "--porcelain", "-z"])

        let answer = try readWorktrees(of: repo)

        XCTAssertThrowsError(try answer.get())
        XCTAssertNil(GitRepoStatus.worktrees(repo, on: .thisMac), "a failed read was remembered as no worktrees")
    }

    func test_refreshWorktrees_reportsNoFailure_onAMacWithoutGit() throws {
        GitCommand.forgetAvailabilityForTesting()
        addTeardownBlock { GitCommand.forgetAvailabilityForTesting() }
        runner.reply(["xcode-select", "-p"], exitingWith: 2)
        let repo = try makeDir("repo", git: true)

        XCTAssertEqual(try readWorktrees(of: repo).get().worktrees, [])
        XCTAssertNil(GitRepoStatus.worktrees(repo, on: .thisMac), "git may be installed before the next read")
    }

    private func readWorktrees(of repo: URL) throws -> Result<WorktreeListing, Error> {
        var answer: Result<WorktreeListing, Error>?
        let landed = expectation(description: "the read lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) {
            answer = $1
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2)
        return try XCTUnwrap(answer)
    }

    func test_refreshWorktrees_keepsTheLastListing_whenTheServerIsMissing() throws {
        let repo = try makeDir("repo", git: true)
        let side = Worktree(path: root.appendingPathComponent("side"), branch: "side", head: "", isLocked: false)
        GitRepoStatus.setWorktreesForTesting(WorktreeListing(commonDir: nil, worktrees: [side]), for: repo)
        runner.fail(FakeRunner.factsArgv)

        XCTAssertThrowsError(try readWorktrees(of: repo).get())
        XCTAssertEqual(GitRepoStatus.worktrees(repo, on: .thisMac)?.worktrees, [side])
    }

    func test_refreshChurn_isNilForAPlainFolderUnderARepoAtHome() throws {
        MachineCommand.homeOverrideForTesting = root
        runner.repo(at: root)
        let plain = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        runner.reply(["git", "--no-optional-locks", "status", "--porcelain=v2", "--branch"], "? untracked.txt")

        var landed = 0
        GitRepoStatus.refreshChurn([plain], on: .thisMac) { landed += 1 }
        waitUntil(landed == 1, "the probe to land")

        XCTAssertNil(GitRepoStatus.churn(plain, on: .thisMac), "home's churn is not this folder's")
    }

    func test_aRemovedWorktree_staysForgottenWhenAProbeThatListedItAnswersLate() async throws {
        let (repo, tree) = try repoWithAWorktree()
        let before = try await withBlockingGit {
            let worktrees = try WorktreeStore.list(in: repo, on: .thisMac, pruning: false)
            return WorktreeListing(commonDir: WorktreeStore.commonDir(of: repo, on: .thisMac), worktrees: worktrees)
        }
        GitRepoStatus.setWorktreesForTesting(before, for: repo)

        var late: WorktreeListing?
        let landed = expectation(description: "the older probe lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, listing in
            late = try? listing.get()
            landed.fulfill()
        }
        GitRepoStatus.forgetWorktree(at: tree, on: .thisMac)
        XCTAssertEqual(GitRepoStatus.worktrees(repo, on: .thisMac)?.worktrees, [])
        await fulfillment(of: [landed], timeout: 20)

        XCTAssertEqual(late?.worktrees.compactMap(\.branch), ["probe"], "premise: the probe still lists it")
        XCTAssertEqual(
            GitRepoStatus.worktrees(repo, on: .thisMac)?.worktrees, [], "a removed worktree must not come back")
    }

    func test_aRemovedWorktree_isNotWrittenBackByAFirstProbeStillRunning() throws {
        let (repo, tree) = try repoWithAWorktree()
        XCTAssertNil(GitRepoStatus.worktrees(repo, on: .thisMac), "premise: nothing is remembered for this folder yet")

        var late: WorktreeListing?
        let landed = expectation(description: "the first probe lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, listing in
            late = try? listing.get()
            landed.fulfill()
        }
        GitRepoStatus.forgetWorktree(at: tree, on: .thisMac)
        wait(for: [landed], timeout: 20)

        XCTAssertEqual(late?.worktrees.compactMap(\.branch), ["probe"], "premise: the probe still lists it")
        XCTAssertNil(
            GitRepoStatus.worktrees(repo, on: .thisMac), "a probe that began before the removal must not remember it")
    }

    private func repoWithAWorktree() throws -> (repo: URL, tree: URL) {
        let repo = try makeDir("work", git: true)
        let tree = try makeDir("wt", git: false)
        let sha = String(repeating: "0", count: 40)
        let listing = [
            ["worktree \(repo.path)", "HEAD \(sha)", "branch refs/heads/main"],
            ["worktree \(tree.path)", "HEAD \(sha)", "branch refs/heads/probe"],
        ]
        runner.reply(
            ["git", "worktree", "list", "--porcelain", "-z"],
            listing.map { $0.joined(separator: "\0") }.joined(separator: "\0\0"))
        runner.reply(["git", "rev-parse", "--git-common-dir"], "\(repo.path)/.git")
        return (repo, tree)
    }
}
