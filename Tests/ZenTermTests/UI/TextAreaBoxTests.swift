import AppKit
import XCTest

@testable import ZenTerm

final class TextAreaBoxTests: WindowTestCase {
    private func box(_ text: String, caret: Int) -> TextAreaBox {
        let box = TextAreaBox(placeholder: "x")
        box.setText(text)
        box.textView.setSelectedRange(NSRange(location: caret, length: 0))
        return box
    }

    @discardableResult
    private func command(_ box: TextAreaBox, _ selector: Selector) -> Bool {
        box.textView(box.textView, doCommandBy: selector)
    }

    func test_up_leavesFromTheStart_butMovesTheCaretMidText() {
        let box = box("line one\nline two", caret: 4)
        var left = 0
        box.onArrowUp = { left += 1 }

        XCTAssertFalse(command(box, #selector(NSResponder.moveUp(_:))), "mid-text Up moves the caret")
        XCTAssertEqual(left, 0)

        box.textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(command(box, #selector(NSResponder.moveUp(_:))), "Up from the start leaves")
        XCTAssertEqual(left, 1)
    }

    func test_down_leavesFromTheEnd_butMovesTheCaretMidText() {
        let text = "line one\nline two"
        let box = box(text, caret: 4)
        var left = 0
        box.onArrowDown = { left += 1 }

        XCTAssertFalse(command(box, #selector(NSResponder.moveDown(_:))), "mid-text Down moves the caret")
        XCTAssertEqual(left, 0)

        box.textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        XCTAssertTrue(command(box, #selector(NSResponder.moveDown(_:))), "Down from the end leaves")
        XCTAssertEqual(left, 1)
    }

    func test_tab_leaves() {
        let box = box("anything", caret: 0)
        var tabbed = 0
        box.onTab = { tabbed += 1 }
        XCTAssertTrue(command(box, #selector(NSResponder.insertTab(_:))))
        XCTAssertEqual(tabbed, 1)
    }

    func test_placeholder_isAnnouncedToVoiceOver() {
        let box = TextAreaBox(placeholder: "What went wrong")

        XCTAssertEqual(
            box.textView.accessibilityPlaceholderValue() as? String, "What went wrong",
            "a placeholder painted in draw is invisible to the accessibility tree on its own")
    }
}
