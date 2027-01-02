import AppKit
import ZenTermCore

nonisolated extension KeyChord {
    // Read once, so a key press makes no core call.
    private static let glyphs = macKeyGlyphs()
    private static let named = Dictionary(uniqueKeysWithValues: glyphs.map { ($0.value, $0.key) })
    private static let shiftedSymbols = macShiftedSymbols()

    init(command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false, key: String) {
        self.init(
            typing: key, with: Modifiers(ctrl: control, shift: shift, alt: option, superKey: command))
    }

    // The core compares scalars, so an accented key is composed however the keyboard sends it.
    private init(typing typed: String, with modifiers: Modifiers) {
        var key = typed.lowercased()
        if key.utf8.count > 1 {
            key = key.precomposedStringWithCanonicalMapping
            key = Self.named[key] ?? key
        } else if modifiers.shift {
            key = Self.shiftedSymbols[key] ?? key
        }
        self.init(modifiers: modifiers, key: key)
    }

    @MainActor init?(event: NSEvent) {
        let modifiers = Modifiers(event.modifierFlags)
        if let key = Self.namesByKeyCode[event.keyCode] {
            self.init(modifiers: modifiers, key: key)
        } else {
            guard let typed = event.charactersIgnoringModifiers, !typed.isEmpty else { return nil }
            self.init(typing: typed, with: modifiers)
        }
    }

    static func parse(_ spec: String) -> KeyChord? {
        parseChord(spec: spec.precomposedStringWithCanonicalMapping, platform: .mac)
    }

    var configToken: String { configToken(platform: .mac) }

    var displayGlyph: String {
        modifiers.glyphs + (Self.glyphs[key] ?? (key.count == 1 ? key.uppercased() : key))
    }

    var namedKeyCode: UInt16? { Self.namesByKeyCode.first { $0.value == key }?.key }

    // Tab is here because its character is `\t`, which renders blank on a keycap and in a config file.
    private static let namesByKeyCode: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up", 36: "enter",
        115: "home", 119: "end", 116: "page_up", 121: "page_down", 48: "tab", 51: "backspace",
    ]
}

nonisolated extension Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self.init(
            ctrl: flags.contains(.control), shift: flags.contains(.shift), alt: flags.contains(.option),
            superKey: flags.contains(.command))
    }

    var flags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if superKey { flags.insert(.command) }
        if shift { flags.insert(.shift) }
        if alt { flags.insert(.option) }
        if ctrl { flags.insert(.control) }
        return flags
    }

    var glyphs: String {
        var glyphs = ""
        if superKey { glyphs += "⌘" }
        if shift { glyphs += "⇧" }
        if alt { glyphs += "⌥" }
        if ctrl { glyphs += "⌃" }
        return glyphs
    }
}

nonisolated extension KeybindLine {
    static func parse(_ value: String) -> KeybindLine? {
        parseKeybind(value: value.precomposedStringWithCanonicalMapping, platform: .mac)
    }
}
