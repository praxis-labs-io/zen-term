import AppKit
import ZenTermCore

enum TextEditingChords {
    /// No ⌘A: AppKit serves Select All from the Edit menu, not from `NSTextView`.
    private static let owned: Set<KeyChord> = [
        KeyChord(command: true, shift: true, key: "up"),
        KeyChord(command: true, shift: true, key: "down"),
        KeyChord(command: true, key: "enter"),
        KeyChord(command: true, shift: true, key: "enter"),
    ]

    /// A focused field's editor is an `NSTextView`, so this covers fields too.
    static func owns(_ chord: KeyChord, firstResponder: NSResponder?) -> Bool {
        guard firstResponder is NSTextView else { return false }
        return owned.contains(chord)
    }
}
