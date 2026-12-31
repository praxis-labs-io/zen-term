import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneMenuWiringTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    func test_menuItemsActOnTheClickedPaneWhenAnotherHasFocus() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        self.controller = controller
        controller.mountAndStart()
        let keys = KeyInterceptor()
        keys.setKeymap(DefaultShortcuts.map)
        keys.onKeyAction = { controller.handle($0) }
        func type(_ key: TypedKey) throws {
            XCTAssertNil(keys.route(try key.event(in: controller.window)))
        }
        func focused() -> TerminalSurface? { controller.modeTarget?.surface }

        let clicked = try XCTUnwrap(focused() as? RecordingSurface)
        let header = try XCTUnwrap(controller.modeTarget?.host.header)
        controller.handle(.command(.splitVertical))
        let other = try XCTUnwrap(focused() as? RecordingSurface)
        XCTAssertFalse(other === clicked)

        clicked.delegate?.surfaceWantsFocus(clicked)
        clicked.delegate?.surface(clicked, wantsMenuAt: NSPoint(x: 100, y: 400), link: nil)
        other.delegate?.surfaceWantsFocus(other)
        XCTAssertTrue(focused() === other)
        try type(.chord("k", .command, keyCode: 40))
        XCTAssertEqual([clicked.clearScreenCount, other.clearScreenCount], [1, 0])
        XCTAssertTrue(focused() === clicked)

        other.delegate?.surfaceWantsFocus(other)
        header.onSecondaryClick?(NSPoint(x: 100, y: 780))
        XCTAssertTrue(focused() === other, "opening a header's menu moves no focus")
        try type(.chord("w", .command, keyCode: 13))
        XCTAssertEqual([clicked.terminated, other.terminated], [true, false])
    }
}
