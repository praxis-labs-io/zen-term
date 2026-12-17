import AppKit

extension Chord {
    static func modifierGlyph(_ flags: NSEvent.ModifierFlags) -> String {
        modifierGlyph(
            command: flags.contains(.command), shift: flags.contains(.shift),
            option: flags.contains(.option), control: flags.contains(.control))
    }

    @MainActor init?(event: NSEvent) {
        let flags = event.modifierFlags
        let key: String
        if let special = Chord.glyphForSpecialKey(event.keyCode) {
            key = special
        } else {
            guard let characters = event.charactersIgnoringModifiers?.lowercased(), !characters.isEmpty else {
                return nil
            }
            key = characters
        }
        self.init(
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control),
            key: key)
    }
}
