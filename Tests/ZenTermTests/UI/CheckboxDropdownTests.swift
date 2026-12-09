import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class CheckboxDropdownTests: WindowTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func makeDropdown(
        _ titles: [String] = ["One", "Two", "Three"], onToggle: @escaping (Int) -> Void = { _ in }
    ) -> CheckboxDropdown {
        let dropdown = CheckboxDropdown(
            title: "All shown",
            items: titles.map { CheckboxDropdownItem(title: $0, isChecked: true) },
            onToggle: onToggle)
        dropdown.translatesAutoresizingMaskIntoConstraints = true
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(dropdown)
        dropdown.frame = NSRect(x: 20, y: 320, width: 220, height: ChromeMetrics.Height.control)
        win.layoutIfNeeded()
        window = win
        win.makeFirstResponder(dropdown)
        return dropdown
    }

    private static let unprinted: [UInt16: String] = [
        36: "\r", 51: "\u{7f}", 53: "\u{1b}", 125: "\u{F701}", 126: "\u{F700}",
    ]

    // Esc goes through the app: the open list's own event monitor is what takes it.
    private func press(_ dropdown: CheckboxDropdown, _ chars: String, code: UInt16, shift: Bool = false) {
        let characters = chars.isEmpty ? Self.unprinted[code] ?? "" : chars
        var flags: NSEvent.ModifierFlags = shift ? [.shift] : []
        if code == 125 || code == 126 { flags.formUnion([.function, .numericPad]) }
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        guard code != 53 else { return NSApp.sendEvent(event) }
        let target: NSResponder = window?.firstResponder ?? dropdown
        target.keyDown(with: event)
    }

    func test_togglingWhileOpen_updatesTheSummaryInTheQueryField() {
        let dropdown = makeDropdown()
        press(dropdown, " ", code: 49)
        XCTAssertEqual(dropdown.shownSummaryForTesting, "All shown")

        dropdown.setItems(
            [CheckboxDropdownItem(title: "One", isChecked: false)] + [
                CheckboxDropdownItem(title: "Two", isChecked: true),
                CheckboxDropdownItem(title: "Three", isChecked: true),
            ], title: "2 of 3 shown")

        XCTAssertEqual(dropdown.shownSummaryForTesting, "2 of 3 shown", "the open field still shows the old count")
        XCTAssertTrue(dropdown.isPopoverOpen, "a toggle must not end the edit")
    }

    func test_typing_narrowsTheListAndShowsTheQuery() {
        let dropdown = makeDropdown([".env", "node_modules", "config/credentials/development.key"])
        press(dropdown, " ", code: 49)

        press(dropdown, "c", code: 8)
        press(dropdown, "r", code: 15)

        XCTAssertEqual(dropdown.list.query, "cr")
        XCTAssertEqual(dropdown.list.visible, [2], "fuzzy, the way the palette matches")
        XCTAssertTrue(dropdown.isEditingForTesting, "the query types into a real field, caret and all")
    }

    func test_spaceTypesIntoTheQuery_andReturnToggles() {
        var toggled: [Int] = []
        let dropdown = makeDropdown([".env", "node_modules"], onToggle: { toggled.append($0) })
        press(dropdown, " ", code: 49)
        press(dropdown, "m", code: 46)
        press(dropdown, "o", code: 31)
        press(dropdown, "d", code: 2)

        press(dropdown, " ", code: 49)
        XCTAssertEqual(dropdown.list.query, "mod ", "an open list's field takes Space like any field")
        XCTAssertEqual(toggled, [])

        press(dropdown, "", code: 51)
        press(dropdown, "\r", code: 36)
        XCTAssertEqual(toggled, [1], "Return toggles the highlighted row, by catalog index")
        XCTAssertTrue(dropdown.isPopoverOpen, "a toggle must not close a multi-select")
    }

    func test_theNonPrintingKeys_doNotEnterTheQuery() {
        let dropdown = makeDropdown([".env", "node_modules"])
        press(dropdown, " ", code: 49)

        for (glyph, code) in [("\u{F729}", UInt16(115)), ("\u{F72B}", 119), ("\u{F72C}", 116)] {
            press(dropdown, glyph, code: code)
        }

        XCTAssertEqual(dropdown.list.query, "")
        XCTAssertEqual(dropdown.list.visible, [0, 1])
    }

    func test_aResizeClosingTheList_clearsTheQueryAndFiresOnClosed() {
        var closed = 0
        let dropdown = makeDropdown([".env", "node_modules"])
        dropdown.onClosed = { closed += 1 }
        press(dropdown, " ", code: 49)
        press(dropdown, "n", code: 45)
        XCTAssertEqual(dropdown.list.query, "n")

        window?.setFrame(NSRect(x: 0, y: 0, width: 500, height: 500), display: false)

        XCTAssertFalse(dropdown.isPopoverOpen)
        XCTAssertEqual(dropdown.list.query, "")
        XCTAssertEqual(dropdown.buttonTitleForTesting, "All shown")
        XCTAssertEqual(closed, 1, "a waiting owner has to hear about it")
    }

    func test_spaceOpensTheList_withVisibleCard() {
        let dropdown = makeDropdown()
        XCTAssertFalse(dropdown.isPopoverOpen)
        press(dropdown, " ", code: 49)
        XCTAssertTrue(dropdown.isPopoverOpen)
    }

    func test_closedArrowsAndTabs_bubbleToTheForm_openArrowsMoveTheHighlight() throws {
        var heard: [String] = []
        let dropdown = makeDropdown()
        let window = try XCTUnwrap(window)
        dropdown.onArrowUp = { heard.append("up") }
        dropdown.onArrowDown = { heard.append("down") }
        dropdown.onArrowLeft = { heard.append("left") }
        dropdown.onTab = { heard.append("tab") }
        dropdown.onBacktab = { heard.append("backtab") }

        for key: TypedKey in [.arrowUp, .arrowDown, .arrowLeft, .tab, .chord("\t", .shift, keyCode: 48)] {
            window.sendEvent(try key.event(in: window))
        }
        XCTAssertEqual(heard, ["up", "down", "left", "tab", "backtab"], "the window skipped the closed list")

        press(dropdown, " ", code: 49)
        press(dropdown, "", code: 125)
        XCTAssertEqual(dropdown.list.highlighted, 1)
        XCTAssertEqual(heard.filter { $0 == "down" }.count, 1, "an open list owns its arrows")
    }

    func test_theWindowResigningKey_closesTheList() {
        let dropdown = makeDropdown()
        press(dropdown, " ", code: 49)
        XCTAssertTrue(dropdown.isPopoverOpen)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)

        waitUntil(!dropdown.isPopoverOpen, "the list to close with the window's focus")
        XCTAssertFalse(dropdown.isEditingForTesting)
    }

    func test_clickTogglesTheClickedRow_andKeepsTheListOpen() throws {
        var toggled: [Int] = []
        let dropdown = makeDropdown(onToggle: { toggled.append($0) })
        dropdown.openList()
        let row = dropdown.rowViewsForTesting[2]
        try sendClick(to: row)
        XCTAssertEqual(toggled, [2])
        XCTAssertTrue(dropdown.isPopoverOpen)
    }

    func test_openingTwice_leavesTheMountedRowsInPlace() {
        let dropdown = makeDropdown()

        dropdown.openList()
        dropdown.openList()

        XCTAssertTrue(dropdown.isPopoverOpen)
        for row in dropdown.rowViewsForTesting {
            XCTAssertNotNil(row.window, "a row view is detached, so the list on screen is stale")
        }
    }

    func test_setItems_updatesTitleAndRows_withoutFiringOnToggle() {
        var toggled: [Int] = []
        let dropdown = makeDropdown(onToggle: { toggled.append($0) })
        dropdown.openList()
        dropdown.setItems(
            [
                CheckboxDropdownItem(title: "One", isChecked: false),
                CheckboxDropdownItem(title: "Two", isChecked: true),
                CheckboxDropdownItem(title: "Three", isChecked: false),
            ], title: "2 hidden")
        XCTAssertEqual(toggled, [])
        XCTAssertEqual(dropdown.buttonTitleForTesting, "2 hidden")
        XCTAssertEqual(dropdown.itemsForTesting.map(\.isChecked), [false, true, false])
        XCTAssertTrue(dropdown.isPopoverOpen, "a reload's re-sync must not eject an open list")
    }
}
