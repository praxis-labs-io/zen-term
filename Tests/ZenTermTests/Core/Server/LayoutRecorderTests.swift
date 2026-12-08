import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutRecorderTests: XCTestCase {
    private struct Refused: Error {}

    private let clock = ManualClock()
    private var layout = LayoutDocument(workspaces: [])
    private var saved: [LayoutDocument] = []
    private var failNext = false
    private var hangs = false
    private var releaseHungWrite: AsyncStream<Void>.Continuation?

    override func tearDown() {
        releaseHungWrite?.finish()
        super.tearDown()
    }

    private func workspace(_ folder: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, host: nil, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder, terminal: nil)),
                    drawers: .init(bottom: nil, right: nil), floats: [])
            ])
    }

    private func recorder(delay: TimeInterval = 0.05, longestWait: TimeInterval = 5) -> LayoutRecorder {
        LayoutRecorder(
            delay: delay, longestWait: longestWait, clock: clock, capture: { [unowned self] in layout },
            save: { [unowned self] json in
                if hangs {
                    let (released, release) = AsyncStream<Void>.makeStream()
                    releaseHungWrite = release
                    for await _ in released {}
                }
                if failNext {
                    failNext = false
                    throw Refused()
                }
                saved.append(try LayoutDocument.decode(json))
            })
    }

    func test_aBurstOfChangesWritesOnceWithTheLastLayout() async {
        let recorder = recorder()
        for folder in ["/a", "/b", "/c"] {
            layout = LayoutDocument(workspaces: [workspace(folder)])
            recorder.layoutChanged()
            clock.advance(by: 0.04)
        }
        XCTAssertNil(recorder.pendingWrite, "a change wrote before the layout settled")

        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value

        XCTAssertEqual(saved, [layout])
        XCTAssertFalse(clock.hasPendingWork)
    }

    func test_anUnchangedLayoutIsNotWrittenAgain() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value
        XCTAssertEqual(saved.count, 1)

        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value

        XCTAssertEqual(saved.count, 1)
    }

    func test_aFailedWriteIsRetriedOnTheNextChange() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        failNext = true
        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value
        XCTAssertTrue(saved.isEmpty)

        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value

        XCTAssertEqual(saved, [layout])
    }

    func test_finishWritesAtOnce_answersOnce_andIgnoresLaterChanges() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        recorder.layoutChanged()
        var calls = 0

        recorder.finish(within: 5) { calls += 1 }

        await waitUntil("the final write") { calls == 1 }
        XCTAssertEqual(saved, [layout])
        clock.advance(by: 5)
        XCTAssertEqual(calls, 1, "finish answered again at its deadline")
        layout = LayoutDocument(workspaces: [])
        recorder.layoutChanged()
        XCTAssertFalse(clock.hasPendingWork, "a change after finish was scheduled")
        await recorder.pendingWrite?.value
        XCTAssertEqual(saved.count, 1, "a change after finish was written")
    }

    func test_finishGivesUpOnAWriteThatNeverLands_atItsDeadline() {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        hangs = true
        var calls = 0

        recorder.finish(within: 0.2) { calls += 1 }
        clock.advance(by: 0.19)
        XCTAssertEqual(calls, 0, "finish gave up before its deadline")

        clock.advance(by: 0.01)

        XCTAssertEqual(calls, 1)
    }

    func test_changesThatNeverSettleAreStillWritten() async {
        let recorder = recorder(delay: 0.1, longestWait: 0.3)
        var folder = 0
        while recorder.pendingWrite == nil, clock.now.timeIntervalSinceReferenceDate < 1 {
            folder += 1
            layout = LayoutDocument(workspaces: [workspace("/\(folder)")])
            recorder.layoutChanged()
            clock.advance(by: 0.02)
        }

        XCTAssertNotNil(recorder.pendingWrite, "a stream of changes held the write back")
        XCTAssertLessThanOrEqual(clock.now.timeIntervalSinceReferenceDate, 0.42)
        await recorder.pendingWrite?.value
        XCTAssertFalse(saved.isEmpty)
    }
}
