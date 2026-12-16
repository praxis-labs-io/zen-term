import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
@Suite(.serialized, .leakChecked, ReducedMotion())
final class PaletteLeadingSpaceTests {
    private let overlay = CommandPaletteOverlay(
        commands: { CommandCatalog.commands(tabCount: 1, workspaceCount: 1) }, onRun: { _ in }, onDismiss: {})
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
        styleMask: [.borderless], backing: .buffered, defer: false)

    @Test func aLeadingSpace_changesNothing() throws {
        let editor = try focusedEditor()
        _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        let selected = overlay.selected
        let rows = overlay.rowViews.map(ObjectIdentifier.init)

        editor.insertText(" ", replacementRange: editor.selectedRange())

        #expect(editor.string == "")
        #expect(overlay.selected == selected, "a reload would take the selection back to the first row")
        #expect(overlay.rowViews.map(ObjectIdentifier.init) == rows)
    }

    @Test func deletingTheFirstWord_orPasting_leavesNoLeadingSpace() throws {
        let editor = try focusedEditor()
        editor.insertText("new tab", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 3, length: 0))

        editor.deleteWordBackward(nil)
        #expect(editor.string == "tab")

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("  close pane", forType: .string)
        editor.selectAll(nil)
        #expect(editor.readSelection(from: pasteboard, type: .string))
        #expect(editor.string == "close pane")
    }

    @Test func theSearchField_editsThroughTheChromesEditor() throws {
        let editor = try #require(try focusedEditor() as? ChromeTextView)
        #expect(editor.textLayoutManager == nil, "TextKit 2 has no hook for an unfocused selection's color")
    }

    private func focusedEditor() throws -> NSTextView {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        overlay.focusQuery()
        return try #require(window.firstResponder as? NSTextView)
    }
}
