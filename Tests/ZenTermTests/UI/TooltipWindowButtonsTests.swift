import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class TooltipWindowButtonsTests: WindowTestCase {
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

    func test_aSidebarRowScrolledUnderTheWindowButtons_showsItsTooltipClearOfThem() throws {
        // swiftlint:disable:next window_controller_in_tests - the sidebar's real layout against the window's own title bar buttons
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        controller = c
        for index in 1...12 {
            _ = c.addWorkspaceForTesting(name: "repo \(index)", folder: FileManager.default.temporaryDirectory)
        }
        let content = try XCTUnwrap(c.window.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(c.sidebarForTesting.view.rowsForTesting.count, 13, "the sidebar lists every workspace")
        let row = try XCTUnwrap(c.sidebarForTesting.view.rowsForTesting.first)
        let scroll = try XCTUnwrap(row.enclosingScrollView)
        let clip = scroll.contentView
        let rowInClip = clip.convert(row.bounds, from: row)
        var target = clip.bounds
        target.origin.y = clip.isFlipped ? rowInClip.minY : rowInClip.maxY - clip.bounds.height
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(clip)
        let scrolledRow = clip.convert(row.bounds, from: row)
        XCTAssertEqual(
            clip.isFlipped ? scrolledRow.minY : scrolledRow.maxY, clip.isFlipped ? clip.bounds.minY : clip.bounds.maxY,
            "the first row sits at the top of the sidebar's scroll view")
        let enter = try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: c.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
                userData: nil))

        row.mouseEntered(with: enter)
        clock.advance(by: Motion.hoverIntent)

        let tooltip = try XCTUnwrap(TooltipPresenter.shared.tooltipForTesting, "the row's tooltip shows")
        let tooltipFrame = content.convert(tooltip.bounds, from: tooltip)
        let buttons = HostWindow.windowButtonTypes.compactMap { c.window.standardWindowButton($0) }
        XCTAssertEqual(buttons.count, 3)
        for button in buttons {
            let buttonFrame = content.convert(button.bounds, from: button)
            XCTAssertFalse(
                tooltipFrame.intersects(buttonFrame),
                "the tooltip at \(tooltipFrame) sits under the window button at \(buttonFrame)")
        }
    }
}
