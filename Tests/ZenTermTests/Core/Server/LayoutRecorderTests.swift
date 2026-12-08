import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutRecorderTests: XCTestCase {
    private struct Refused: Error {}

    private var layout = LayoutDocument(workspaces: [])
    private var saved: [LayoutDocument] = []
    private var failNext = false
    private var hangs = false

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
            delay: delay, longestWait: longestWait, storedSchema: storedSchema, capture: { [unowned self] in layout },
            save: { [unowned self] json in
                if hangs { try await Task.sleep(nanoseconds: 60_000_000_000) }
                if failNext {
                    failNext = false
                    throw Refused()
                }
                saved.append(try LayoutDocument.decode(json))
            })
    }

    private func settle(_ seconds: TimeInterval = 0.3) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func test_aBurstOfChangesWritesOnceWithTheLastLayout() {
        let recorder = recorder()
        for folder in ["/a", "/b", "/c"] {
            layout = LayoutDocument(workspaces: [workspace(folder)])
            recorder.layoutChanged()
        }

        waitUntil(!saved.isEmpty, "the write")
        settle()

        XCTAssertEqual(saved, [layout])
    }

    func test_aStoredDocumentWithANewerSchemaIsNeverWritten_notOnAChange_aRecordOrAQuit() {
        let recorder = recorder(storedSchema: LayoutDocument.currentSchema + 1)
        layout = LayoutDocument(workspaces: [workspace("/a")])

        recorder.layoutChanged()
        settle()
        XCTAssertNil(recorder.record())
        var finished = false
        recorder.finish(within: 1) { finished = true }
        waitUntil(finished, "the quit")

        XCTAssertEqual(saved, [], "the recorder wrote over a newer app's document")
    }

    func test_aStoredDocumentWithTheCurrentSchemaIsWritten() {
        let recorder = recorder(storedSchema: LayoutDocument.currentSchema)
        layout = LayoutDocument(workspaces: [workspace("/a")])

        recorder.record()

        waitUntil(!saved.isEmpty, "the write")
        XCTAssertEqual(saved, [layout])
    }

    func test_anUnchangedLayoutIsNotWrittenAgain() {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        recorder.layoutChanged()
        waitUntil(saved.count == 1, "the first write")

        recorder.layoutChanged()
        settle()

        XCTAssertEqual(saved.count, 1)
    }

    func test_aFailedWriteIsRetriedOnTheNextChange() {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        failNext = true
        recorder.layoutChanged()
        settle()
        XCTAssertTrue(saved.isEmpty)

        recorder.layoutChanged()

        waitUntil(saved == [layout], "the retried write")
    }

    func test_finishWritesAtOnce_andIgnoresLaterChanges() {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        recorder.layoutChanged()
        var finished = false

        recorder.finish(within: 5) { finished = true }

        waitUntil(finished, "the final write")
        XCTAssertEqual(saved, [layout])
        layout = LayoutDocument(workspaces: [])
        recorder.layoutChanged()
        settle()
        XCTAssertEqual(saved.count, 1, "a change after finish was written")
    }

    func test_finishGivesUpOnAWriteThatNeverLands() {
        let recorder = recorder()
        layout = LayoutDocument(workspaces: [workspace("/a")])
        hangs = true
        var calls = 0
        let started = Date()

        recorder.finish(within: 0.2) { calls += 1 }

        waitUntil(calls == 1, "finish to give up")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        settle()
        XCTAssertEqual(calls, 1)
    }

    func test_changesThatNeverSettleAreStillWritten() {
        let recorder = recorder(delay: 0.1, longestWait: 0.3)
        let started = Date()
        var folder = 0
        while saved.isEmpty, Date().timeIntervalSince(started) < 2 {
            folder += 1
            layout = LayoutDocument(workspaces: [workspace("/\(folder)")])
            recorder.layoutChanged()
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }

        XCTAssertFalse(saved.isEmpty, "a stream of changes held the write back")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }
}
