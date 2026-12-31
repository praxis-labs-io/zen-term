import AppLog
import Foundation
import ZenTermCore

// Logs and reports what the core ignored or moved, in the core's order.
struct ConfiguredKeymap {
    let map: Keymap
    // Leaves out an action that lost its chord, so the writer never turns a conflict into an unbind.
    let unbound: Set<KeyAction>
    let diagnostics: [ConfigDiagnostic]

    // The closures are `@MainActor` because a plain function type erases `KeyboardLayout.canType`'s isolation.
    @MainActor
    init(
        floats: [ToolFloat], keybinds: [KeybindLine],
        canType: @MainActor (KeyChord) -> Bool = KeyboardLayout.canType,
        protected: @MainActor () -> Set<KeyChord> = MenuShortcuts.protected,
        menuOwner: @MainActor (KeyChord) -> String? = MenuShortcuts.owner
    ) {
        let menu = protected()
        let bound = keybinds.compactMap { line -> KeyChord? in
            if case .bind(_, let chord) = line { return chord }
            return nil
        }
        let assembled = assembleKeymap(
            platform: .mac,
            floats: floats.map {
                FloatShortcut(id: $0.id.precomposedStringWithCanonicalMapping, chord: $0.toggle)
            },
            lines: keybinds,
            refused: RefusedChords(
                menu: Array(menu), untypeable: bound.filter { !menu.contains($0) && !canType($0) }))
        map = assembled.keymap
        unbound = Set(assembled.unbound)
        for note in assembled.notes { Self.log(note, floats: floats) }
        diagnostics =
            assembled.conflicts.map {
                ConfigDiagnostic(scope: .keybind($0.displaced), problem: .chordTaken($0.chord, by: $0.winner))
            }
            + assembled.notes.compactMap { Self.diagnostic(for: $0, floats: floats, menuOwner: menuOwner) }
    }

    private static func log(_ note: KeymapNote, floats: [ToolFloat]) {
        switch note {
        case .floatUnbindIgnored(let id):
            Log.warning(
                "GeneralConfig: keybind toggle_float:\(id)=none can't unbind a float. Its "
                    + "chord is the `key:` on its float line: ignored", category: .keybinds)
        case .untypeableBindIgnored(let action, let chord):
            Log.warning(
                "GeneralConfig: keybind \(action.token())=\(chord.configToken) can't be typed: ignored",
                category: .keybinds)
        case .menuBindIgnored(let action, let chord):
            Log.warning(
                "GeneralConfig: keybind \(action.token())=\(chord.configToken) is a menu shortcut: ignored",
                category: .keybinds)
        case .menuFloatKeyIgnored(let place):
            let float = floats[Int(place)]
            Log.warning(
                "GeneralConfig: float \(float.id) key \(float.toggle.configToken) is a menu shortcut: ignored",
                category: .keybinds)
        case .unknownFloatIgnored(let id):
            Log.warning(
                "GeneralConfig: keybind action toggle_float:\(id) names no configured float: ignored",
                category: .keybinds)
        case .rebound(let chord, let from, let to):
            Log.info(
                "GeneralConfig: chord \(chord.displayGlyph) rebound from \(from.token()) to \(to.token())",
                category: .keybinds)
        }
    }

    @MainActor
    private static func diagnostic(
        for note: KeymapNote, floats: [ToolFloat], menuOwner: @MainActor (KeyChord) -> String?
    ) -> ConfigDiagnostic? {
        switch note {
        case .untypeableBindIgnored(let action, let chord):
            return ConfigDiagnostic(scope: .keybind(action), problem: .unusableBind(chord))
        case .menuBindIgnored(let action, let chord):
            return ConfigDiagnostic(
                scope: .keybind(action), problem: .menuBind(chord, menuItem: menuOwner(chord)))
        case .menuFloatKeyIgnored(let place):
            let float = floats[Int(place)]
            return ConfigDiagnostic(
                scope: .toolFloatField(id: float.id, label: float.title),
                problem: .floatMenuKey(float.toggle, menuItem: menuOwner(float.toggle)))
        case .floatUnbindIgnored, .unknownFloatIgnored, .rebound: return nil
        }
    }
}
