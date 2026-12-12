import AppKit
import XCTest

@testable import ZenTerm

final class RowFillSlideTests: WindowTestCase {
    private var window: NSWindow!
    private var host: FlippedView!
    private var rows: [NavRow] = []
    private var slide: RowFillSlide!

    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { false }
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 200), styleMask: [.titled], backing: .buffered,
            defer: false)
        host = FlippedView(frame: try XCTUnwrap(window.contentView).bounds)
        window.contentView?.addSubview(host)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: ChromeMetrics.Spacing.s12),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        slide = RowFillSlide(host: host)
        rows = ["one", "two", "three"].map { NavRow(title: $0) {} }
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            slide.adopt(row)
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        host.layoutSubtreeIfNeeded()
    }

    override func tearDownWithError() throws {
        window = nil
        host = nil
        rows = []
        slide = nil
        try super.tearDownWithError()
    }

    func test_focusLeavingTheList_startsNoSlide() {
        window.makeFirstResponder(rows[0])

        window.makeFirstResponder(nil)

        XCTAssertFalse(slide.isSlidingForTesting(.focus))
    }

    func test_aListWhoseFocusStrengthensCurrent_carriesNoFocusFill_andKeepsItsCurrentRowFullWhileFocused() {
        for row in rows { row.focusStrengthensCurrent = true }
        rows[0].isCurrent = true
        window.makeFirstResponder(rows[0])

        rows[0].isCurrent = false
        rows[1].isCurrent = true
        window.makeFirstResponder(rows[1])

        XCTAssertFalse(slide.isSlidingForTesting(.focus))
        XCTAssertFalse(slide.marks(rows[1], with: .focus))
        XCTAssertTrue(slide.holdsKeyboardFocus)
        window.makeFirstResponder(nil)
        XCTAssertFalse(slide.holdsKeyboardFocus, "focus in the detail dims the current row")
    }
}
