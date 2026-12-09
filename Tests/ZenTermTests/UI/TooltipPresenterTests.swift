import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class TooltipPresenterTests: WindowTestCase {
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
}
