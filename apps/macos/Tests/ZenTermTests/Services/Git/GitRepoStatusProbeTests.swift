import WorktreeKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class GitRepoStatusProbeTests: XCTestCase {
    private let air = Machine.remote("air")
    private let facts = [
        "git", "rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel", "HEAD", "--abbrev-ref", "HEAD",
    ]
    private let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"
    private var runner: FakeRunner!
    private var clock: ManualClock!
    private var originalClock: MainClock!
    private var repo: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        GitRepoStatus.resetForTesting()
        runner = FakeRunner()
        let runner = runner!
        MachineCommand.runOverrideForTesting = { runner.answer($0) }
        clock = ManualClock()
        originalClock = WindowController.clock
        WindowController.clock = clock
        repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: head, atomically: true, encoding: .utf8)
        try stampHead(at: 1)
    }

    override func tearDown() {
        MachineCommand.runOverrideForTesting = nil
        WindowController.clock = originalClock
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: repo)
        super.tearDown()
    }

    private var head: URL { repo.appendingPathComponent(".git/HEAD") }

    private var gitCalls: [[String]] { runner.ran.map(\.argv).filter { $0.first == "git" } }

    private var revParses: Int { runner.ran.filter { $0.argv == facts }.count }

    private func stampHead(at seconds: TimeInterval) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceReferenceDate: seconds)], ofItemAtPath: head.path)
    }

    private func refresh(_ folder: URL, on machine: Machine) {
        var landed = false
        GitRepoStatus.refresh([folder], on: machine) { landed = true }
        waitUntil(landed, "the branch probe to land")
    }

    func test_refreshRunsTheWalkAndGitOnQueuesWithFourSlots() async {
        let walked = expectation(description: "the refresh checks for .git")
        let walkLimits = OSAllocatedUnfairLock(initialState: Set<Int?>())
        GitRepoStatus.gitEntryWalkOverrideForTesting.withLock {
            $0.find = { folder in
                _ = walkLimits.withLock { $0.insert(OperationQueue.current?.maxConcurrentOperationCount) }
                walked.fulfill()
                return folder.appendingPathComponent(".git")
            }
        }
        defer { GitRepoStatus.gitEntryWalkOverrideForTesting.withLock { $0 = .init() } }
        let runner = runner!
        let gitLimits = OSAllocatedUnfairLock(initialState: Set<Int?>())
        MachineCommand.runOverrideForTesting = {
            _ = gitLimits.withLock { $0.insert(OperationQueue.current?.maxConcurrentOperationCount) }
            return runner.answer($0)
        }
        var landed = false

        GitRepoStatus.refresh([repo], on: .thisMac) { landed = true }
        await GitRepoStatus.settleProbesForTesting()
        await fulfillment(of: [walked], timeout: 2)

        XCTAssertTrue(landed)
        XCTAssertEqual(gitCalls, [facts])
        XCTAssertEqual(walkLimits.withLock { $0 }, [4])
        XCTAssertEqual(gitLimits.withLock { $0 }, [4])
    }

    func test_folderReadsRunGitOnSeparateQueuesWithFourSlots() async {
        let runner = runner!
        let observedQueues = OSAllocatedUnfairLock(initialState: [OperationQueue]())
        MachineCommand.runOverrideForTesting = {
            if let queue = OperationQueue.current { observedQueues.withLock { $0.append(queue) } }
            return runner.answer($0)
        }
        var landed = 0

        _ = GitRepoStatus.createOptions(in: repo, on: air) { _ in landed += 1 }
        await GitRepoStatus.settleProbesForTesting()
        let options = observedQueues.withLock { queues in
            defer { queues.removeAll() }
            return queues
        }
        _ = GitRepoStatus.probe(repo, on: air) { _ in landed += 1 }
        await GitRepoStatus.settleProbesForTesting()
        let probes = observedQueues.withLock { $0 }

        XCTAssertEqual(landed, 2)
        XCTAssertEqual(gitCalls.filter { $0 == facts }.count, 2)
        XCTAssertEqual(Set(options.map(\.maxConcurrentOperationCount)), [4])
        XCTAssertEqual(Set(probes.map(\.maxConcurrentOperationCount)), [4])
        XCTAssertNotEqual(options.first, probes.first)
    }

    func test_refreshDoesNotQueueAnotherWalkBehindFourStalledWalks() async throws {
        let stalled = (0..<4).map { repo.appendingPathComponent("stalled-\($0)", isDirectory: true) }
        let healthy = repo.appendingPathComponent("healthy", isDirectory: true)
        let started = expectation(description: "all four stalled walks start")
        started.expectedFulfillmentCount = stalled.count
        let release = DispatchSemaphore(value: 0)
        let observedQueue = OSAllocatedUnfairLock<OperationQueue?>(initialState: nil)
        GitRepoStatus.gitEntryWalkOverrideForTesting.withLock {
            $0.deadline = 0
            $0.find = { folder in
                if stalled.contains(folder) {
                    observedQueue.withLock { $0 = OperationQueue.current }
                    started.fulfill()
                    release.wait()
                }
                return nil
            }
        }
        defer { GitRepoStatus.gitEntryWalkOverrideForTesting.withLock { $0 = .init() } }
        addTeardownBlock { for _ in stalled { release.signal() } }
        GitRepoStatus.refresh(stalled, on: .thisMac) {}
        await fulfillment(of: [started], timeout: 2)

        GitRepoStatus.refresh([healthy], on: .thisMac) {}
        await GitRepoStatus.settleProbesForTesting()

        XCTAssertEqual(GitRepoStatus.known(healthy, on: .thisMac), false)
        XCTAssertFalse(GitRepoStatus.walksGitEntryForTesting(healthy))
        let queue = try XCTUnwrap(observedQueue.withLock { $0 })
        for _ in stalled { release.signal() }
        await withCheckedContinuation { ready in queue.addBarrierBlock { ready.resume() } }
    }

    func test_thisMac_runsNoGitWhileTheHeadFileKeepsItsTime() {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")

        refresh(repo, on: .thisMac)
        clock.advance(by: 60)
        refresh(repo, on: .thisMac)
        refresh(repo, on: .thisMac)

        XCTAssertEqual(revParses, 1)
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "main")
    }

    func test_thisMac_rerunsGitWhenTheHeadFileChanges() throws {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")
        refresh(repo, on: .thisMac)

        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nfeature")
        try stampHead(at: 2)
        refresh(repo, on: .thisMac)

        XCTAssertEqual(revParses, 2)
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature")
    }

    func test_remote_rerunsGitOnlyAfterTheIntervalOrInANewFolder() {
        let app = URL(fileURLWithPath: "/home/drew/app", isDirectory: true)
        let web = URL(fileURLWithPath: "/home/drew/web", isDirectory: true)
        runner.reply(facts, "/home/drew/app/.git\n\n/home/drew/app\n\(sha)\nmain")

        refresh(app, on: air)
        clock.advance(by: WindowController.remoteBranchProbeInterval - 1)
        refresh(app, on: air)
        XCTAssertEqual(runner.ran.filter { $0.argv == facts }.map(\.folder), [app])

        refresh(web, on: air)
        clock.advance(by: 1)
        refresh(app, on: air)
        XCTAssertEqual(runner.ran.filter { $0.argv == facts }.map(\.folder), [app, web, app])
    }

    func test_aBranchProbeCancelledDuringItsGit_landsNothing() {
        let held = runner.hold(facts)
        var landed = false
        let token = GitRepoStatus.refresh([repo], on: .thisMac) { landed = true }
        waitUntil(held.isWaiting, "the branch probe to reach git")

        token.cancel()
        held.release()
        waitUntil(token.isSettledForTesting, "the branch probe to end")
        drainMainQueue()

        XCTAssertFalse(landed)
        XCTAssertNil(GitRepoStatus.known(repo, on: .thisMac))
    }

    func test_aChurnProbeCancelledDuringItsFirstGit_runsNoStatus() {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")
        let held = runner.hold(facts)
        let token = GitRepoStatus.refreshChurn([repo], on: .thisMac) {}
        waitUntil(held.isWaiting, "the churn probe to reach git")

        token.cancel()
        held.release()
        waitUntil(token.isSettledForTesting, "the churn probe to end")

        XCTAssertEqual(gitCalls, [facts])
    }

    func test_aWorktreeProbeCancelledDuringItsFirstGit_runsNoListing() {
        let commonDir = ["git", "rev-parse", "--git-common-dir"]
        let held = runner.hold(commonDir)
        let token = GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { _, _ in }
        waitUntil(held.isWaiting, "the worktree probe to reach git")

        token.cancel()
        held.release()
        waitUntil(token.isSettledForTesting, "the worktree probe to end")

        XCTAssertEqual(gitCalls, [commonDir])
    }

    func test_aFinishedProbe_freesItsToken() {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")
        weak var token: GitRepoStatus.RefreshToken?
        var landed = false
        autoreleasepool {
            token = GitRepoStatus.refresh([repo], on: .thisMac) { landed = true }
        }
        waitUntil(landed, "the branch probe to land")

        waitUntil(token == nil, "the token to go once its probe is done")
    }
}
