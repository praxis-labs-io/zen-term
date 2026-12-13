import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class WebPaneOpeningTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private let root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        // swiftlint:disable:next window_controller_in_tests - the wiring tests for the web pane commands and address rows
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: root)
        c.mountAndStart()
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func hostOfPage(_ c: WindowController) throws -> PanelHostView {
        let page = try XCTUnwrap(c.pages().first?.page.page, "no web pane opened")
        return try XCTUnwrap(
            descendants(of: try XCTUnwrap(c.window.contentView)).compactMap { $0 as? PanelHostView }
                .first { page.view.isDescendant(of: $0) }, "the web pane is not in the window")
    }

    private func addressHasKeyboard(_ c: WindowController) throws -> Bool {
        let header = try XCTUnwrap(try hostOfPage(c).header)
        let editor = try XCTUnwrap(c.window.firstResponder as? NSTextView, "no field editor has the keyboard")
        return (editor.delegate as? NSView)?.isDescendant(of: header) == true
    }

    func test_aWebPaneCommand_opensABlankPaneBesideTheFocusedOne_withItsAddressTakingTheKeyboard() throws {
        let c = makeWindow()
        let tabs = c.tabOrderForTesting.count

        let key = KeyInterceptor()
        key.setKeymap([Chord(command: true, option: true, key: "w"): .newWebPane(.left)])
        key.onReservedChord = { c.handle($0) }
        key.start()
        defer { key.stop() }
        NSApp.sendEvent(try TypedKey.chord("w", [.command, .option], keyCode: 13).event(in: c.window))

        XCTAssertEqual(c.pages().count, 1)
        XCTAssertNil(c.pages().first?.page.page.url, "an empty address loaded a page")
        XCTAssertEqual(c.tabOrderForTesting.count, tabs, "a pane placement opened a tab")
        XCTAssertTrue(try addressHasKeyboard(c))
    }

    func test_theCommandPalette_opensATypedAddressInANewTab() throws {
        let file = root.appendingPathComponent("palette-page-\(UUID()).html")
        try Data("<p>page</p>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let c = makeWindow()
        let tabs = c.tabOrderForTesting.count
        c.handle(.toggleCommandPalette)
        let content = try XCTUnwrap(c.window.contentView)
        let palette = try XCTUnwrap(descendants(of: content).compactMap { $0 as? CommandPaletteOverlay }.first)
        let field = try XCTUnwrap(
            descendants(of: palette).compactMap { $0 as? NSTextField }.first { $0.delegate === palette })

        XCTAssertTrue(c.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(file.path, replacementRange: editor.selectedRange())
        waitUntil(
            (palette.rowViews.first as? SelectableRowView)?.title == "Open \(file.path) in New Tab",
            "the palette to list the address")
        c.window.sendEvent(try TypedKey.returnKey.event(in: c.window))

        XCTAssertEqual(c.tabOrderForTesting.count, tabs + 1)
        XCTAssertEqual(c.pages().first?.page.page.url, file.standardizedFileURL)
        XCTAssertEqual(c.pages().first?.tab, c.activeTabIDForTesting, "the page's tab is not the one showing")
    }
}
