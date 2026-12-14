import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
final class WorktreeRemovalTrackerTests: XCTestCase {
    private let clock = ManualClock()
    private lazy var tracker = WorktreeRemovalTracker(clock: clock)
    private let path = URL(fileURLWithPath: "/tmp/zenterm-worktrees/app-abc/feature-x")

    func test_aPathIsNotRemovingUntilItBegins() {
        XCTAssertFalse(tracker.isRemoving(path))
        tracker.begin(path)
        XCTAssertTrue(tracker.isRemoving(path))
    }

    func test_finishClearsIt() {
        tracker.begin(path)
        tracker.finish(path)
        XCTAssertFalse(tracker.isRemoving(path))
    }

    func test_anUnstandardizedPathMatchesTheOneThatBegan() {
        tracker.begin(path)
        let noisy = URL(fileURLWithPath: "/tmp/zenterm-worktrees/app-abc/./feature-x")
        XCTAssertTrue(tracker.isRemoving(noisy))
    }

    func test_oneRemovalDoesNotClaimAnother() {
        tracker.begin(path)
        XCTAssertFalse(tracker.isRemoving(path.deletingLastPathComponent().appendingPathComponent("other")))
    }

    func test_removeClearsTheClaimAndSaysToRelist() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-removal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        let treePath = root.appendingPathComponent("wt", isDirectory: true)
        _ = try GitFixture.run(["worktree", "add", "-b", "probe", treePath.path], in: repo)
        let worktree = Worktree(path: treePath, branch: "probe", head: "abc1234", isLocked: false)

        var changes: [String] = []
        tracker.onChanged = { change in
            switch change {
            case .began: changes.append("began")
            case .removed(_, let closer): changes.append("removed by \(closer)")
            case .failed: changes.append("failed")
            }
        }
        var failure: Error?
        let done = expectation(description: "the delete lands")
        tracker.remove(worktree, in: repo) { error in
            failure = error
            done.fulfill()
        }
        XCTAssertTrue(tracker.isRemoving(treePath), "the claim goes in before the picker rebuilds")
        wait(for: [done], timeout: 30)

        XCTAssertNil(failure)
        XCTAssertFalse(tracker.isRemoving(treePath))
        XCTAssertEqual(changes, ["began", "removed by user"], "removed is what closes the tabs, as the person's close")
        XCTAssertFalse(FileManager.default.fileExists(atPath: treePath.path))
    }

    func test_aRemovalElsewhere_closesTheTabsAsAnAgentsClose() {
        var closers: [TerminalCloser] = []
        tracker.onChanged = { if case .removed(_, let closer) = $0 { closers.append(closer) } }

        tracker.removedElsewhere(path)

        XCTAssertEqual(closers, [.agent])
    }

    func test_removeRefusesAPathAlreadyInFlight() {
        let worktree = Worktree(path: path, branch: "probe", head: "abc1234", isLocked: false)
        tracker.begin(path)
        var changes = 0
        tracker.onChanged = { _ in changes += 1 }
        var refusal: Error?

        tracker.remove(worktree, in: path.deletingLastPathComponent()) { refusal = $0 }

        XCTAssertEqual(refusal as? WorktreeStore.WorktreeError, .alreadyRemoving("probe"))
        XCTAssertTrue(tracker.isRemoving(path), "the first removal keeps its claim")
        XCTAssertEqual(changes, 0, "nothing to announce: the claim was already there")
    }

    func test_whenIdleRunsAtOnceWithNothingInFlight() {
        var ran = false
        tracker.whenIdle { ran = true }
        XCTAssertTrue(ran)
    }

    func test_whenIdleWaitsForTheLastRemoval() {
        let other = path.deletingLastPathComponent().appendingPathComponent("other")
        tracker.begin(path)
        tracker.begin(other)
        var ran = false
        tracker.whenIdle { ran = true }

        tracker.finish(path)
        XCTAssertFalse(ran, "one of two done is not idle")
        tracker.finish(other)
        XCTAssertTrue(ran)
    }

    func test_whenIdleGivesUpAfterItsBudget() {
        tracker.begin(path)
        var ran = false
        tracker.whenIdle(within: 5) { ran = true }

        clock.advance(by: 4)
        XCTAssertFalse(ran, "the budget has not passed")
        clock.advance(by: 1)

        XCTAssertTrue(ran)
    }

    func test_whenIdleRunsOnceWhenBothTheFinishAndTheBudgetLand() {
        tracker.begin(path)
        var runs = 0
        tracker.whenIdle(within: 5) { runs += 1 }
        tracker.finish(path)
        XCTAssertEqual(runs, 1)

        clock.advance(by: 5)

        XCTAssertEqual(runs, 1)
    }
}
