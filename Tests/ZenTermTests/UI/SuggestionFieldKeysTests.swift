import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SuggestionFieldKeysTests {
    private let field: SuggestionField = {
        let field = SuggestionField(placeholder: "feature/name", leading: .symbol("arrow.branch"))
        field.setSuggestions(["feature/zen-454", "feature/zen-481", "main"])
        return field
    }()

    private func type(_ text: String) {
        field.box.setText(text)
        field.box.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field.field))
    }

    private func down() {
        _ = field.box.control(field.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
    }

    @Test func returnWithNoList_advancesTheForm() {
        var advanced = 0
        field.onEnter = { advanced += 1 }
        type("qqqq")

        field.box.onEnter?()

        #expect(advanced == 1)
    }

    @Test func escapeWithNoList_goesOnToTheCard() {
        type("qqqq")

        let claimed = field.box.control(
            field.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))

        #expect(!claimed, "Esc goes on to the card, which closes")
    }

    @Test func returnCommitsTheHighlightedBranch_insteadOfAdvancingTheForm() {
        var advanced = 0
        field.onEnter = { advanced += 1 }
        type("zen")
        down()

        field.box.onEnter?()

        #expect(field.text == "feature/zen-481")
        #expect(!field.suggestionsForTesting.isOpen)
        #expect(advanced == 0)
    }

    @Test func tabTakesTheListDownOnTheWayOut() {
        var left = 0
        field.onTab = { left += 1 }
        type("zen")

        field.box.onTab?()

        #expect(!field.suggestionsForTesting.isOpen)
        #expect(left == 1)
    }

    @Test func closingTheList_leavesTheTypedTextAlone() {
        type("zen")
        #expect(field.suggestionsForTesting.isOpen)

        field.closeList()

        #expect(!field.suggestionsForTesting.isOpen)
        #expect(field.text == "zen")
    }

    @Test func leavingTheWindow_takesTheListWithIt() {
        type("zen")
        #expect(field.suggestionsForTesting.isOpen)

        field.viewDidMoveToWindow()

        #expect(!field.suggestionsForTesting.isOpen)
    }

    @Test func submittingTheNewWorktreeCard_takesTheListDown() throws {
        let overlay = NewWorktreeOverlay(
            workspace: Workspace(
                title: "ZenTerm", path: URL(fileURLWithPath: "/tmp/zenterm-fixture"), tabs: [], env: [:]),
            options: WorktreeStore.CreateOptions(
                branches: ["main", "main-ish"], defaultBase: "origin/main", currentBranch: nil, holders: [:]),
            onSubmit: { _ in }, onCancel: {}, onDismiss: {}, onEditWorkspace: nil)
        let branchField = try #require(Self.descendants(of: overlay).compactMap { $0 as? SuggestionField }.first)
        branchField.box.setText("main")
        branchField.box.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: branchField.field))
        #expect(branchField.suggestionsForTesting.isOpen)

        try #require(
            Self.descendants(of: overlay).compactMap { $0 as? AppButton }.first { $0.title == "Create Worktree" }
        )
        .onTap()

        #expect(!branchField.suggestionsForTesting.isOpen)
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
