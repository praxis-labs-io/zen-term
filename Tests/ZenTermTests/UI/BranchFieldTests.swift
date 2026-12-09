import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct BranchFieldTests {
    private let field = BranchField()

    init() {
        field.setBranches(["main", "feature/zen-454", "feature/zen-481", "refactor/flags"], notes: [:])
    }

    private func type(_ text: String) {
        field.box.setText(text)
        field.box.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field.box.field))
    }

    @Test func returnWithNoListAdvancesTheForm() throws {
        var advanced = 0
        field.onEnter = { advanced += 1 }
        type("qqqq")
        #expect(field.suggestionsForTesting.pick == nil, "premise: no branch matches")

        let enter = try #require(field.box.onEnter)
        enter()

        #expect(advanced == 1)
    }

    @Test func escapeWithNoListIsNotConsumed() {
        type("qqqq")
        #expect(!field.suggestionsForTesting.isOpen, "premise: no branch matches")

        let claimed = field.box.control(
            field.box.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))

        #expect(!claimed, "Esc goes on to the card, which closes")
    }
}
