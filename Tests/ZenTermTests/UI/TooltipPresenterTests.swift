import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class TooltipPresenterTests: WindowTestCase {
    private let originalClock = TooltipPresenter.shared.clock

    override func setUpWithError() throws {
        try super.setUpWithError()
        TooltipPresenter.shared.clock = clock
    }

    override func tearDownWithError() throws {
        TooltipPresenter.shared.clock = originalClock
        try super.tearDownWithError()
    }

    func test_presentingATooltip_conflictsWithNoConstraint() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let source = NSView(frame: NSRect(x: 400, y: 300, width: 24, height: 24))
        window.contentView?.addSubview(source)

        let conflicts = constraintConflicts {
            TooltipPresenter.shared.scheduleShow(for: source, label: "New tab", shortcut: "⌘T")
            clock.advance(by: Motion.hoverIntent)
            XCTAssertNotNil(TooltipPresenter.shared.tooltipForTesting, "the tooltip shows after the hover delay")
        }
        TooltipPresenter.shared.dismiss()

        XCTAssertEqual(conflicts, [])
    }

    func test_relabelingDuringTheHoverDelay_showsTheNewLabel() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let source = NSView(frame: NSRect(x: 400, y: 300, width: 24, height: 24))
        window.contentView?.addSubview(source)

        TooltipPresenter.shared.scheduleShow(for: source, label: "Keep Awake", shortcut: nil)
        TooltipPresenter.shared.relabel(for: source, label: "Keep Awake: This Mac", shortcut: nil, style: .line)
        clock.advance(by: Motion.hoverIntent)
        XCTAssertNotNil(TooltipPresenter.shared.tooltipForTesting, "the tooltip shows after the hover delay")

        XCTAssertEqual(TooltipPresenter.shared.tooltipForTesting?.labelForTesting, "Keep Awake: This Mac")
        TooltipPresenter.shared.dismiss()
    }
}
