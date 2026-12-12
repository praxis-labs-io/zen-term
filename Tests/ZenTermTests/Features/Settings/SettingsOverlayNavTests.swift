import AppKit
import XCTest

@testable import ZenTerm

final class SettingsOverlayNavTests: WindowTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private final class BareSection: SettingsSection {
        let navTitle = "Test"
        var onExitToNav: (() -> Void)?
        func makeDetailView() -> NSView { NSView() }
        func detailStops() -> [NSView] { [] }
        func sectionWillHide() {}
        func reapplyTheme() {}
    }

    private final class DropdownSection: SettingsSection {
        let navTitle = "Picker"
        var onExitToNav: (() -> Void)?
        let dropdown = Dropdown(
            items: [DropdownItem(title: "One", group: nil, note: nil, isSelected: true)],
            selectedIndex: 0, onChange: { _ in })
        func makeDetailView() -> NSView {
            let host = NSView()
            dropdown.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(dropdown)
            return host
        }
        func detailStops() -> [NSView] { [dropdown] }
        func sectionWillHide() {}
        func reapplyTheme() {}
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func mountNav(onReportIssue: @escaping () -> Void) -> (overlay: SettingsOverlay, window: NSWindow) {
        let overlay = SettingsOverlay(
            sections: [BareSection()], capturer: nil,
            onClose: {})
        overlay.onReportIssue = onReportIssue
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        window = win
        return (overlay, win)
    }

    private func reportButton(_ overlay: NSView) -> AppButton? {
        descendants(of: overlay).compactMap { $0 as? AppButton }.first { $0.title == "Report an Issue" }
    }

    func test_reportButton_firesOnReportIssue() {
        var reported = 0
        let (overlay, _) = mountNav(onReportIssue: { reported += 1 })

        reportButton(overlay)?.onTap()

        XCTAssertEqual(reported, 1, "tapping the nav's Report button opens the composer")
    }

    func test_downFromLastNavRow_reachesReportButton() {
        let (overlay, win) = mountNav(onReportIssue: {})
        let lastRow = descendants(of: overlay).compactMap { $0 as? NavRow }.last
        win.makeFirstResponder(lastRow)

        lastRow?.onArrowDown?()

        XCTAssertTrue(
            KeyboardFocus.isFocused(reportButton(overlay)!, in: win),
            "Down from the last section row focuses the Report button")
    }

    func test_upFromTheFirstNavRow_staysOnIt() {
        let overlay = SettingsOverlay(sections: [BareSection(), BareSection()], capturer: nil, onClose: {})
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        window = win
        let rows = descendants(of: overlay).compactMap { $0 as? NavRow }
        XCTAssertEqual(rows.count, 2)
        win.makeFirstResponder(rows[0])

        rows[0].keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                windowNumber: 0, context: nil, characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}",
                isARepeat: false, keyCode: 126)!)

        XCTAssertIdentical(win.firstResponder, rows[0], "Up wrapped from the first section")
    }

    private final class MarkProbeSection: SettingsSection {
        let navTitle = "Probe"
        var onExitToNav: (() -> Void)?
        weak var window: NSWindow?
        var rowMarkedWhenBuilt: Bool?
        func makeDetailView() -> NSView {
            let row = window?.firstResponder as? NavRow
            rowMarkedWhenBuilt = row?.titleForTesting == navTitle && row?.isCurrent == true
            return NSView()
        }
        func detailStops() -> [NSView] { [] }
        func sectionWillHide() {}
        func reapplyTheme() {}
    }

    func test_arrowingToASection_marksAndFocusesItsRow_beforeItsDetailBuilds() {
        let probe = MarkProbeSection()
        let overlay = SettingsOverlay(sections: [BareSection(), probe], capturer: nil, onClose: {})
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        window = win
        probe.window = win
        let rows = descendants(of: overlay).compactMap { $0 as? NavRow }
        win.makeFirstResponder(rows[0])

        rows[0].onArrowDown?()

        XCTAssertEqual(probe.rowMarkedWhenBuilt, true, "the highlight commits before a slow detail builds")
    }

    private final class CountingSection: SettingsSection {
        let navTitle = "Counted"
        var onExitToNav: (() -> Void)?
        var builds = 0
        var hides = 0
        func makeDetailView() -> NSView {
            builds += 1
            return NSView()
        }
        func detailStops() -> [NSView] { [] }
        func sectionWillHide() { hides += 1 }
        func reapplyTheme() {}
    }

    func test_aRepeatingArrow_movesTheMark_andBuildsTheDetailOnceWhenTheKeyLifts() {
        let (first, second, rows, win) = mountCounting()

        rows[0].onArrowRepeat?(1)

        XCTAssertTrue(rows[1].isCurrent)
        XCTAssertIdentical(win.firstResponder, rows[1])
        XCTAssertEqual(second.builds, 0, "a held arrow waits on no detail")
        XCTAssertEqual(first.hides, 0, "the shown section stays until another replaces it")

        rows[1].onArrowRelease?()
        rows[1].onArrowRelease?()

        XCTAssertEqual(second.builds, 1)
        XCTAssertEqual(first.hides, 1)
    }

    private func mountCounting() -> (CountingSection, CountingSection, [NavRow], NSWindow) {
        let first = CountingSection()
        let second = CountingSection()
        let overlay = SettingsOverlay(sections: [first, second], capturer: nil, onClose: {})
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        window = win
        let rows = descendants(of: overlay).compactMap { $0 as? NavRow }
        win.makeFirstResponder(rows[0])
        return (first, second, rows, win)
    }

    func test_focusLeavingTheNavDuringAHold_showsThePendingSection() {
        let (_, second, rows, win) = mountCounting()
        rows[0].onArrowRepeat?(1)
        XCTAssertEqual(second.builds, 0, "premise: the hold left the section pending")

        win.makeFirstResponder(nil)

        XCTAssertEqual(second.builds, 1, "the nav and the section agree once the hold's key-up can no longer arrive")
    }

    func test_theWindowResigningKeyDuringAHold_showsThePendingSection() {
        let (_, second, rows, win) = mountCounting()
        rows[0].onArrowRepeat?(1)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: win)

        XCTAssertEqual(second.builds, 1)
    }

    func test_upFromTheReportButton_selectsTheLastSection() {
        let (_, second, rows, win) = mountCounting()
        let report = descendants(of: win.contentView!).compactMap { $0 as? AppButton }
            .first { $0.title == "Report an Issue" }
        win.makeFirstResponder(report)

        report?.onArrowUp?()

        XCTAssertIdentical(win.firstResponder, rows[1])
        XCTAssertTrue(rows[1].isCurrent, "focus and the one highlight stay on the same row")
        XCTAssertEqual(second.builds, 1)

        win.makeFirstResponder(report)
        report?.onArrowUp?()

        XCTAssertIdentical(win.firstResponder, rows[1])
        XCTAssertEqual(second.builds, 1, "a section already shown keeps its scroll and its loaded state")
    }

    func test_aHoldPendingAtTeardown_neverMountsItsSection() {
        let (_, second, rows, win) = mountCounting()
        rows[0].onArrowRepeat?(1)
        let overlay = descendants(of: win.contentView!).compactMap { $0 as? SettingsOverlay }.first
        overlay?.windowWillTearDown()

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: win)

        XCTAssertEqual(second.builds, 0, "a section built after teardown would never hear sectionWillHide")
    }

    func test_dismissing_endsAnArmedCaptureOnce() {
        let capturer = FakeKeybindCapturer()
        let overlay = SettingsOverlay(sections: [BareSection()], capturer: capturer, onClose: {})

        overlay.animateOut {}
        overlay.animateOut {}

        XCTAssertEqual(capturer.endCount, 1)
    }

    private func mount(_ section: SettingsSection, onClose: @escaping () -> Void) -> NSWindow {
        let overlay = SettingsOverlay(
            sections: [section], capturer: nil,
            onClose: onClose)
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        self.window = window
        return window
    }

    @discardableResult
    private func pressEscape(in window: NSWindow) -> Bool {
        let esc = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        return window.contentView!.performKeyEquivalent(with: esc)
    }

    func test_escape_fromNavRow_closesTheCard() {
        var closed = 0
        let window = mount(BareSection(), onClose: { closed += 1 })

        XCTAssertTrue(pressEscape(in: window), "the card root must claim Esc")

        XCTAssertEqual(closed, 1)
    }

}
