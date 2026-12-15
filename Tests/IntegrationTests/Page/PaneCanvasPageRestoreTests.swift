import AppKit
import LayoutKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneCanvasPageRestoreTests {
    private static func restorePage(_ url: URL, sessionState: Data? = nil) -> PaneCanvasController {
        let layout = LayoutDocument.Pane.leaf(
            LayoutDocument.Terminal(
                cwd: "/tmp",
                page: LayoutDocument.Page(url: url.absoluteString, token: nil, sessionState: sessionState)))
        let controller = PaneCanvasController(
            restoring: layout, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        controller.pageFolders = nil
        controller.pageImages = PageImageStore(folder: nil)
        controller.start()
        return controller
    }

    @Test func aRestoredWebPaneComesBackToItsHistory_andAScrollChangesNoLayout() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("restored-history-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.html")
        let second = folder.appendingPathComponent("second.html")
        try "<p>first</p>".write(to: first, atomically: true, encoding: .utf8)
        try "<body style=\"height: 5000px\">second</body>".write(to: second, atomically: true, encoding: .utf8)

        let original = Self.restorePage(first)
        defer { original.shutdown(by: .agent) }
        let page = try #require(original.pageHandles.first?.page)
        page.view.setFrameSize(NSSize(width: 600, height: 400))
        try #require(await page.settled(within: 10).error == nil)
        page.load(second)
        try #require(await page.settled(within: 10).error == nil)
        var layoutChanges = 0
        original.onLayoutChanged = { layoutChanges += 1 }
        let before = page.sessionState
        _ = try await page.evaluate("scrollTo(0, 1200)", within: 5)
        await waitUntil("WebKit to record the scroll") { page.sessionState != before }
        #expect(layoutChanges == 0, "a scroll changed the layout")

        guard case .leaf(let saved) = original.layout(address: { _ in nil }) else {
            Issue.record("the web pane was not a leaf")
            return
        }
        let state = try #require(saved.page?.sessionState, "the layout stored no session state")
        let restored = Self.restorePage(first, sessionState: state)
        defer { restored.shutdown(by: .agent) }
        let back = try #require(restored.pageHandles.first?.page)
        try #require(await back.settled(within: 10).error == nil)
        #expect(back.url == second, "the restored page lost the page it was on")
        #expect(back.canGoBack, "the restored page lost its back list")
    }

    @Test func aRefusedSessionStateLoadsTheStoredURL() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("refused-state-\(UUID()).html")
        try "<title>Fallback</title>".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let restored = Self.restorePage(file, sessionState: Data("stale".utf8))
        defer { restored.shutdown(by: .agent) }
        let page = try #require(restored.pageHandles.first?.page)
        let load = await page.settled(within: 10)
        try #require(load.error == nil)
        #expect(load.url == file.absoluteString && load.title == "Fallback")
    }
}
