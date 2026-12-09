import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TextAreaBoxTests {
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

    @Test func up_leavesFromTheStart_butMovesTheCaretMidText() {
        let box = box("line one\nline two", caret: 4)
        var left = 0
        box.onArrowUp = { left += 1 }

        #expect(!command(box, #selector(NSResponder.moveUp(_:))), "mid-text Up moves the caret")
        #expect(left == 0)

        box.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(command(box, #selector(NSResponder.moveUp(_:))), "Up from the start leaves")
        #expect(left == 1)
    }

    @Test func down_leavesFromTheEnd_butMovesTheCaretMidText() {
        let text = "line one\nline two"
        let box = box(text, caret: 4)
        var left = 0
        box.onArrowDown = { left += 1 }

        #expect(!command(box, #selector(NSResponder.moveDown(_:))), "mid-text Down moves the caret")
        #expect(left == 0)

        box.textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        #expect(command(box, #selector(NSResponder.moveDown(_:))), "Down from the end leaves")
        #expect(left == 1)
    }

    @Test func tab_leaves() {
        let box = box("anything", caret: 0)
        var tabbed = 0
        box.onTab = { tabbed += 1 }
        #expect(command(box, #selector(NSResponder.insertTab(_:))))
        #expect(tabbed == 1)
    }

    @Test func placeholder_isAnnouncedToVoiceOver() {
        let box = TextAreaBox(placeholder: "What went wrong")

        #expect(
            box.textView.accessibilityPlaceholderValue() == "What went wrong",
            "a placeholder painted in draw is invisible to the accessibility tree on its own")
    }
}
