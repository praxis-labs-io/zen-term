import AppKit

// What held the keyboard inside a canvas before a rebuild took its views out of the window. A text field gets it
// back with its selection.
struct CanvasKeyFocus {
    private let field: NSTextField?
    private let selection: NSRange?

    init?(in canvas: NSView, headers: [PaneHeader]) {
        guard let responder = canvas.window?.firstResponder as? NSView,
            responder.isDescendant(of: canvas) || headers.contains(where: { $0.holdsResponder(responder) })
        else { return nil }
        let editor = responder as? NSTextView
        field = editor?.delegate as? NSTextField
        selection = editor?.selectedRange()
    }

    // False when a pane held the keyboard, or its field left the canvas.
    func restoreField(in canvas: NSView) -> Bool {
        guard let field, let window = canvas.window, field.isDescendant(of: canvas), window.makeFirstResponder(field)
        else { return false }
        if let selection { field.currentEditor()?.selectedRange = selection }
        return true
    }
}
