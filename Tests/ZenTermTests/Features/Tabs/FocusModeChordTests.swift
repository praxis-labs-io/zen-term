import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class FocusModeChordTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        spawned = []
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

    private func hosts(_ c: WindowController) -> [PanelHostView] {
        descendants(of: c.window.contentView!).compactMap { $0 as? PanelHostView }
    }

    private func paneHosts(_ c: WindowController) -> [PanelHostView] {
        hosts(c).filter { $0.header?.controlsForTesting.contains(.splitHorizontal) == true }
    }

    private func drawers(_ c: WindowController) -> [PanelHostView] {
        hosts(c).filter { !paneHosts(c).contains($0) }
    }

    private func focusModeToasts(_ c: WindowController) -> [ToastView] {
        descendants(of: c.window.contentView!).compactMap { $0 as? ToastView }.filter {
            $0.titleForTesting == "Focus Mode"
        }
    }

    private func settle(_ c: WindowController) { c.window.contentView?.layoutSubtreeIfNeeded() }

    private func press(_ action: KeyInterceptor.ReservedChord, in c: WindowController) {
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

    private func zoomedBottomDrawer(_ c: WindowController) throws -> PanelHostView {
        c.handle(.toggleBottomDrawer)
        settle(c)
        let drawer = try XCTUnwrap(drawers(c).first)
        c.handle(.toggleZoom)
        settle(c)
        XCTAssertTrue(drawer.isZoomed)
        return drawer
    }

    func test_aZoomedDrawersOwnToggle_endsFocusMode_andHidesIt() throws {
        let c = makeWindow()
        let drawer = try zoomedBottomDrawer(c)
        let shell = try XCTUnwrap(spawned.first { $0.view.isDescendant(of: drawer) })

        press(.toggleBottomDrawer, in: c)

        XCTAssertFalse(drawer.isZoomed)
        XCTAssertNil(drawer.window, "the drawer is still on screen")
        XCTAssertNotNil(paneHosts(c).first?.window, "the panes are back")
        XCTAssertFalse(shell.terminated)
        XCTAssertEqual(focusModeToasts(c).count, 0, "it toasted instead")
    }

    func test_aClosedDrawersToggle_whileTheOtherDrawerIsZoomed_opensItZoomed() throws {
        let c = makeWindow()
        let bottom = try zoomedBottomDrawer(c)

        press(.toggleRightDrawer, in: c)

        let right = try XCTUnwrap(drawers(c).first, "the right drawer did not open")
        XCTAssertNotIdentical(right, bottom)
        XCTAssertTrue(right.isZoomed)
        XCTAssertFalse(bottom.isZoomed)
        XCTAssertNil(bottom.window, "the bottom drawer shows beside the zoom")
        XCTAssertEqual(focusModeToasts(c).count, 0)
    }
    func test_anOpenDrawerCoveredByAZoomedDrawer_takesFocusMode_onItsToggle() throws {
        let c = makeWindow()
        c.handle(.toggleRightDrawer)
        settle(c)
        let right = try XCTUnwrap(drawers(c).first)
        c.handle(.toggleBottomDrawer)
        settle(c)
        let bottom = try XCTUnwrap(drawers(c).first { $0 !== right })
        c.handle(.toggleZoom)
        settle(c)
        XCTAssertTrue(bottom.isZoomed)

        press(.toggleRightDrawer, in: c)

        XCTAssertTrue(right.isZoomed, "Focus Mode did not move to the right drawer")
        XCTAssertNotNil(right.window, "the right drawer closed")
        XCTAssertFalse(bottom.isZoomed)
        XCTAssertNil(bottom.window, "the bottom drawer shows beside the zoom")
        XCTAssertEqual(focusModeToasts(c).count, 0)
    }

    func test_anOpenDrawerCoveredByAZoomedPane_takesFocusMode_onItsToggle() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        settle(c)
        let drawer = try XCTUnwrap(drawers(c).first)
        c.handle(.navUp)
        settle(c)
        let pane = try XCTUnwrap(c.focusedPanelForTesting)
        XCTAssertTrue(paneHosts(c).contains(pane))
        c.handle(.toggleZoom)
        settle(c)
        XCTAssertTrue(pane.isZoomed)
        XCTAssertNil(drawer.window)

        press(.toggleBottomDrawer, in: c)

        XCTAssertTrue(drawer.isZoomed, "Focus Mode did not move to the drawer")
        XCTAssertNotNil(drawer.window, "the drawer closed")
        XCTAssertFalse(pane.isZoomed)
        XCTAssertIdentical(c.focusedPanelForTesting, drawer)

        press(.toggleBottomDrawer, in: c)

        XCTAssertFalse(drawer.isZoomed)
        XCTAssertNil(drawer.window, "its own toggle did not hide it")
        XCTAssertNotNil(pane.window, "the pane is back")
        XCTAssertFalse(pane.isZoomed)
    }

    func test_aClosedDrawersToggle_whileAPaneIsZoomed_opensItZoomed() throws {
        let c = makeWindow()
        let (zoomed, other) = try zoomedSplitPair(c)

        press(.toggleBottomDrawer, in: c)

        let drawer = try XCTUnwrap(drawers(c).first, "the drawer did not open")
        XCTAssertTrue(drawer.isZoomed)
        XCTAssertIdentical(c.focusedPanelForTesting, drawer)
        XCTAssertFalse(zoomed.isZoomed)
        XCTAssertNil(other.window, "the panes show beside the zoom")
        XCTAssertEqual(focusModeToasts(c).count, 0)
    }
    func test_navLeft_inFocusMode_reachesTheSidebar_andNavRightReturnsToTheZoomedPane() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        press(.navLeft, in: c)

        XCTAssertTrue(c.sidebarForTesting.hasFocus, "nav left did not reach the sidebar")
        XCTAssertTrue(zoomed.isZoomed, "reaching the sidebar ended Focus Mode")
        XCTAssertEqual(focusModeToasts(c).count, 0)

        press(.navRight, in: c)

        XCTAssertFalse(c.sidebarForTesting.hasFocus)
        XCTAssertTrue(zoomed.isZoomed, "returning ended Focus Mode")
        XCTAssertIdentical(c.focusedPanelForTesting, zoomed)
    }

    func test_navRight_inFocusMode_toasts_andKeepsTheZoom() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        press(.navRight, in: c)

        XCTAssertTrue(zoomed.isZoomed)
        XCTAssertIdentical(c.focusedPanelForTesting, zoomed)
        XCTAssertEqual(focusModeToasts(c).count, 1)
    }
    func test_aPaneCycle_inFocusMode_toasts_andKeepsTheZoom() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        press(.nextPane, in: c)

        XCTAssertTrue(zoomed.isZoomed)
        XCTAssertIdentical(c.focusedPanelForTesting, zoomed)
        XCTAssertEqual(focusModeToasts(c).count, 1)
    }
    func test_focusSidebar_inFocusMode_reachesTheSidebar_andKeepsFocusMode() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        press(.focusSidebar, in: c)

        XCTAssertTrue(c.sidebarForTesting.hasFocus)
        XCTAssertTrue(zoomed.isZoomed)
    }

    func test_splitAndResize_inFocusMode_stillToast() throws {
        let c = makeWindow()
        let (zoomed, _) = try zoomedSplitPair(c)

        press(.splitVertical, in: c)

        XCTAssertTrue(zoomed.isZoomed)
        XCTAssertEqual(focusModeToasts(c).count, 1, "split did not toast")

        press(.resizeLeft, in: c)

        XCTAssertTrue(zoomed.isZoomed)
        XCTAssertEqual(focusModeToasts(c).count, 2, "resize did not toast")
        c.handle(.toggleZoom)
        settle(c)
        XCTAssertEqual(paneHosts(c).count, 2, "the split went through behind the zoom")
    }
}
