import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class FocusModeActionTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?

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
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func focusModeToasts(_ c: WindowController) -> [ToastView] {
        descendants(of: c.window.contentView!).compactMap { $0 as? ToastView }.filter {
            $0.titleForTesting == "Focus Mode"
        }
    }

    private func settle(_ c: WindowController) { c.window.contentView?.layoutSubtreeIfNeeded() }

    private func run(_ action: KeyInterceptor.ReservedChord, in c: WindowController) {
        c.handle(action)
        settle(c)
    }

    private func zoomedSplitPair(_ c: WindowController) throws -> (zoomed: PanelHostView, other: PanelHostView) {
        c.handle(.splitVertical)
        settle(c)
        let right = try XCTUnwrap(c.focusedPanelForTesting)
        c.handle(.navLeft)
        settle(c)
        let left = try XCTUnwrap(c.focusedPanelForTesting)
        XCTAssertNotIdentical(left, right)
        c.handle(.toggleZoom)
        settle(c)
        XCTAssertTrue(left.isZoomed)
        return (left, right)
    }

    func test_navLeft_inFocusMode_reachesTheSidebar_andNavRightReturnsToTheZoomedPane() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        run(.navLeft, in: c)

        XCTAssertTrue(c.sidebarForTesting.hasFocus, "nav left did not reach the sidebar")
        XCTAssertTrue(zoomed.isZoomed, "reaching the sidebar ended Focus Mode")
        XCTAssertEqual(focusModeToasts(c).count, 0)

        run(.navRight, in: c)

        XCTAssertFalse(c.sidebarForTesting.hasFocus)
        XCTAssertTrue(zoomed.isZoomed, "returning ended Focus Mode")
        XCTAssertIdentical(c.focusedPanelForTesting, zoomed)
    }

    func test_focusSidebar_inFocusMode_reachesTheSidebar_andKeepsFocusMode() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        run(.focusSidebar, in: c)

        XCTAssertTrue(c.sidebarForTesting.hasFocus)
        XCTAssertTrue(zoomed.isZoomed)
    }

}
