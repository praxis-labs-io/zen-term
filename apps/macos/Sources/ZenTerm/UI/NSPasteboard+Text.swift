import AppKit

extension NSPasteboard {
    func replaceContents(with text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}
