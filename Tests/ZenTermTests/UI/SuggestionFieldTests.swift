import XCTest

@testable import ZenTerm

final class SuggestionFieldTests: XCTestCase {
    private var window: NSWindow!
    private var field: SuggestionField!

    override func setUp() {
        super.setUp()
        field = SuggestionField(placeholder: "feature/name", leading: .symbol("arrow.branch"))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(field)
        field.frame = NSRect(x: 20, y: 300, width: 420, height: ChromeMetrics.Height.control)
        window.contentView?.layoutSubtreeIfNeeded()
        field.setSuggestions(["feature/zen-454", "feature/zen-481", "main", "refactor/flags"])
    }

    override func tearDown() {
        field.closeList()
        window = nil
        field = nil
        super.tearDown()
    }

    private func type(_ text: String) {
        field.box.setText(text)
        field.box.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field.box.field))
    }

    private func pressEscape() {
        NSApp.sendEvent(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
    }

    private func fieldClaimsEscape() -> Bool {
        field.box.control(
            field.box.field, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    }

    func test_returnWithNoListAdvancesTheForm() {
        var advanced = 0
        field.onEnter = { advanced += 1 }
        type("qqqq")

        field.box.onEnter?()

        XCTAssertEqual(advanced, 1)
    }

    func test_escapeTakesTheListDownAndKeepsTheCard() {
        var advanced = 0
        field.onEnter = { advanced += 1 }
        type("zen")
        XCTAssertTrue(field.isListOpen)

        pressEscape()

        XCTAssertFalse(field.isListOpen)
        XCTAssertEqual(field.text, "zen")
        field.box.onEnter?()
        XCTAssertEqual(field.text, "zen", "Return committed a branch from the closed list")
        XCTAssertEqual(advanced, 1)
    }

    func test_aClickInTheField_closesTheListAndReachesTheField() {
        type("zen")
        let point = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!

        XCTAssertTrue(field.listFilterForTesting(click) === click, "the click goes on to place the caret")
        XCTAssertFalse(field.isListOpen)
    }

    func test_escapeWithNoListIsNotConsumed() {
        type("qqqq")

        XCTAssertFalse(fieldClaimsEscape(), "Esc goes on to the card, which closes")
    }

    func test_leavingTheWindowTakesTheListWithIt() {
        type("zen")

        field.removeFromSuperview()

        XCTAssertFalse(field.isListOpen)
    }
}
