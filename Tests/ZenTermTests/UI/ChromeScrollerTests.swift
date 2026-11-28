import AppKit
import XCTest

@testable import ZenTerm

final class ChromeScrollerTests: WindowTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func mounted(_ scroll: FadingScrollView, documentHeight: CGFloat = 1000) -> FadingScrollView {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        if scroll.documentView == nil { scroll.documentView = FlippedView() }
        scroll.documentView?.frame = NSRect(x: 0, y: 0, width: 240, height: documentHeight)
        scroll.translatesAutoresizingMaskIntoConstraints = true
        scroll.frame = win.contentView!.bounds
        win.contentView?.addSubview(scroll)
        scroll.tile()
        window = win
        return scroll
    }

    private func scroller(of scroll: NSScrollView) throws -> ChromeScroller {
        try XCTUnwrap(scroll.verticalScroller as? ChromeScroller)
    }

    private func crossing(_ type: NSEvent.EventType, at point: NSPoint, of scroller: ChromeScroller) throws {
        let event = try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: type, location: scroller.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, trackingNumber: 0,
                userData: nil))
        if type == .mouseEntered { scroller.mouseEntered(with: event) } else { scroller.mouseExited(with: event) }
    }

    private func inside(_ scroller: ChromeScroller) -> NSPoint {
        NSPoint(x: scroller.bounds.midX, y: scroller.bounds.midY)
    }

    private func outside(_ scroller: ChromeScroller) -> NSPoint {
        NSPoint(x: scroller.bounds.minX - 20, y: scroller.bounds.midY)
    }

    func test_everyVerticalScrollArea_drawsOurScroller() throws {
        XCTAssertNoThrow(try scroller(of: FadingScrollView()))
        XCTAssertNoThrow(try scroller(of: FadingScrollView(document: FlippedView())))
        XCTAssertFalse(FadingScrollView(axis: .horizontal).verticalScroller is ChromeScroller)
    }

    func test_aLegacyStylePreference_neitherBringsBackTheTrackNorNarrowsTheContent() throws {
        let scroll = mounted(FadingScrollView())

        scroll.scrollerStyle = .legacy
        try scroller(of: scroll).scrollerStyle = .legacy
        scroll.tile()

        XCTAssertEqual(scroll.scrollerStyle, .overlay)
        XCTAssertEqual(try scroller(of: scroll).scrollerStyle, .overlay)
        XCTAssertEqual(scroll.contentView.frame.width, scroll.bounds.width, "a legacy scroller tiles a gutter")
    }

    func test_theKnob_widensAndDarkensUnderThePointer_andSettlesWhenItLeaves() throws {
        let scroller = try scroller(of: mounted(FadingScrollView()))
        let chrome = Theme.current.chrome
        let restWidth = try XCTUnwrap(scroller.knobPath).bounds.width
        XCTAssertEqual(scroller.knobColor, chrome.fill(alpha: ChromeTheme.divider))

        try crossing(.mouseEntered, at: inside(scroller), of: scroller)

        XCTAssertEqual(scroller.knobColor, chrome.ink(.faint))
        XCTAssertGreaterThan(try XCTUnwrap(scroller.knobPath).bounds.width, restWidth)

        try crossing(.mouseExited, at: outside(scroller), of: scroller)

        XCTAssertEqual(scroller.knobColor, chrome.fill(alpha: ChromeTheme.divider))
        XCTAssertEqual(try XCTUnwrap(scroller.knobPath).bounds.width, restWidth)
    }

    func test_anExitFromAnotherTrackingArea_inTheLane_keepsTheKnobWide() throws {
        let scroller = try scroller(of: mounted(FadingScrollView()))
        try crossing(.mouseEntered, at: inside(scroller), of: scroller)

        try crossing(.mouseExited, at: inside(scroller), of: scroller)

        XCTAssertEqual(scroller.knobState, .pointerInLane)
    }

    func test_aHoverCover_dropsTheKnobsHover() throws {
        let scroller = try scroller(of: mounted(FadingScrollView()))
        try crossing(.mouseEntered, at: inside(scroller), of: scroller)

        scroller.setHoverSuppressed(true)

        XCTAssertEqual(scroller.knobState, .rest)
    }

    func test_theKnob_fitsInsideItsLane() throws {
        let scroller = try scroller(of: mounted(FadingScrollView()))
        try crossing(.mouseEntered, at: inside(scroller), of: scroller)

        let knob = try XCTUnwrap(scroller.knobPath).bounds

        XCTAssertTrue(scroller.bounds.contains(knob), "a knob past the lane's edge is clipped flat")
    }
}
