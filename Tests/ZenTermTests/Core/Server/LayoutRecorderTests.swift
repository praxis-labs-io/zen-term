import LayoutKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class LayoutRecorderTests: XCTestCase {
    private struct Refused: Error {}

    private let clock = ManualClock()
    private var layout = LayoutDocument(workspaces: [])
    private var saved: [LayoutDocument] = []
    private var failNext: Error?
    private var hungWrite: AsyncStream<Void>?

    private func workspace(_ folder: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder, terminal: nil)),
                    drawers: .init(bottom: nil, right: nil), floats: [])
            ])
    }

    private func recorder(
        delay: TimeInterval = 0.05, longestWait: TimeInterval = 5, storedSchema: Int? = nil
    ) -> LayoutRecorder {
        LayoutRecorder(
            delay: delay, longestWait: longestWait, clock: clock, storedSchema: storedSchema,
            capture: { [unowned self] in layout },
            save: { [unowned self] document in
                if let hungWrite {
                    for await _ in hungWrite {}
                }
                if let failure = failNext {
                    failNext = nil
                    throw failure
                }
                saved.append(document)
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

    func test_aStoredDocumentWithANewerSchemaIsNeverWritten_notOnAChange_aRecordOrAQuit() {
        let recorder = recorder(storedSchema: LayoutDocument.currentSchema + 1)
        layout = LayoutDocument(workspaces: [workspace("/a")])

        recorder.layoutChanged()
        XCTAssertFalse(clock.hasPendingWork, "a change scheduled a write over a newer app's document")
        XCTAssertNil(recorder.record())
        var finished = false
        recorder.finish(within: 1) { finished = true }
        clock.advance(by: 1)

        XCTAssertTrue(finished)
        XCTAssertNil(recorder.pendingWrite)
        XCTAssertEqual(saved, [], "the recorder wrote over a newer app's document")
    }

    func test_aStoredDocumentWithTheCurrentSchemaIsWritten() async {
        let recorder = recorder(storedSchema: LayoutDocument.currentSchema)
        layout = LayoutDocument(workspaces: [workspace("/a")])

        await recorder.record()?.value

        XCTAssertEqual(saved, [layout])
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

    private lazy var pageWorkspace = workspace("/a")

    private func pageLayout(_ state: String) -> LayoutDocument {
        let page = LayoutDocument.Page(url: "http://localhost:3000/", token: 7, sessionState: Data(state.utf8))
        var workspace = pageWorkspace
        workspace.tabs[0].panes = .leaf(LayoutDocument.Terminal(cwd: "/a", page: page))
        return LayoutDocument(workspaces: [workspace])
    }

    func test_aScrolledPageStaysSettledAndTakesAnotherWritersChange_andAQuitWritesItsState() async {
        let recorder = recorder()
        layout = pageLayout("top")
        await recorder.record()?.value
        XCTAssertEqual(saved.count, 1)

        layout = pageLayout("scrolled")

        XCTAssertTrue(recorder.isSettled, "a scroll alone unsettled the layout")
        XCTAssertNotNil(recorder.applying(pageLayout("top")) {}, "a scroll alone held back another writer's change")
        XCTAssertFalse(clock.hasPendingWork, "a scroll alone scheduled a write")
        var finished = false
        recorder.finish(within: 1) { finished = true }
        await recorder.pendingWrite?.value

        XCTAssertTrue(finished)
        XCTAssertEqual(saved.last, pageLayout("scrolled"), "the quit did not write the page's last state")
    }

    func test_aFailedWriteIsRetriedOnTheNextChange() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        failNext = Refused()
        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value
        XCTAssertTrue(saved.isEmpty)

        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value

        XCTAssertEqual(saved, [layout])
    }

    func test_aWriteThatFindsANewerSchemaStopsEveryLaterWrite() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        failNext = LayoutSyncSlot.Refusal.newerSchema(LayoutDocument.currentSchema + 1)
        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.pendingWrite?.value

        layout = LayoutDocument(workspaces: [workspace("/b")])
        recorder.layoutChanged()
        clock.advance(by: 0.05)
        await recorder.record()?.value

        XCTAssertEqual(saved, [], "the recorder wrote over a newer app's document")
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

    func test_finishGivesUpOnAWriteThatNeverLands_atItsDeadline() async {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        let (hung, release) = AsyncStream<Void>.makeStream()
        hungWrite = hung
        var calls = 0

        recorder.finish(within: 0.2) { calls += 1 }
        clock.advance(by: 0.19)
        XCTAssertEqual(calls, 0, "finish gave up before its deadline")

        clock.advance(by: 0.01)

        XCTAssertEqual(calls, 1)
        release.finish()
        await recorder.pendingWrite?.value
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
