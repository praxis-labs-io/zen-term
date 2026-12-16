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
    private let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500))

    @Test func aLeadingSpace_leavesTheListAlone() throws {
        let editor = try focusedEditor()
        _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        let selected = overlay.selected
        let rows = overlay.rowViews.map(ObjectIdentifier.init)

        editor.insertText(" ", replacementRange: editor.selectedRange())

        #expect(overlay.currentQuery == "")
        #expect(overlay.selected == selected, "a reload would take the selection back to the first row")
        #expect(overlay.rowViews.map(ObjectIdentifier.init) == rows)
    }

    private func focusedEditor() throws -> NSTextView {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        overlay.focusQuery()
        return try #require(window.firstResponder as? NSTextView)
    }
}
