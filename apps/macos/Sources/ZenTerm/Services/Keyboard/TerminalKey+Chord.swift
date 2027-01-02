import AppKit
import TerminalKit
import ZenTermCore

// Takes a value, not an `NSEvent`: the pin-bump baseline asks about a chord nobody pressed.
extension TerminalKey {
    @MainActor
    init?(chord: KeyChord) {
        guard let key = KeyboardLayout.resolve(chord) else { return nil }
        self.init(
            keyCode: key.keyCode, modifiers: chord.modifiers.flags,
            unshiftedCodepoint: key.unshiftedCodepoint, text: key.text)
    }
}
