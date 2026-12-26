import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct InlineRenameFieldTests {
    @Test(arguments: ["next name", "", "current"])
    func returnSubmitsOnlyAnEdit(_ typed: String) {
        var names: [String?] = []
        let field = InlineRenameField(title: "current", placeholder: "default", font: nil, alignment: .left) {
            name, _ in names.append(name)
        }
        let editor = NSTextView()
        editor.string = typed

        #expect(field.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        field.cancel()

        #expect(names == [typed == "current" ? nil : typed])
    }

    @Test func escapeDiscardsTheDraftAndReturnsFocus() {
        var names: [String?] = []
        var shouldRefocus = false
        let field = InlineRenameField(title: "current", placeholder: "default", font: nil, alignment: .left) {
            name, refocus in
            names.append(name)
            shouldRefocus = refocus
        }
        let editor = NSTextView()
        editor.string = "draft"

        #expect(field.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        field.cancel()

        #expect(names == [nil])
        #expect(shouldRefocus)
    }

    @Test func losingFocusDiscardsTheDraftWithoutTakingFocusBack() {
        var cancelled = false
        let field = InlineRenameField(title: "current", placeholder: "default", font: nil, alignment: .left) {
            name, refocus in cancelled = name == nil && !refocus
        }

        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))

        #expect(cancelled)
    }
}
