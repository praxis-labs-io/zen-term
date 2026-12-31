import ZenTermCore

extension KeymapConflict {
    // Read off the diagnostics so every view agrees; a conflict with no possible answer is dropped.
    static func all(in config: GeneralConfig) -> [KeymapConflict] {
        config.configDiagnostics.compactMap { diagnostic in
            guard case .keybind(let displaced) = diagnostic.scope,
                case .chordTaken(let chord, let winner) = diagnostic.problem
            else { return nil }
            let conflict = KeymapConflict(chord: chord, displaced: displaced, winner: winner)
            return (conflict.canAccept() || conflict.canRevert()) ? conflict : nil
        }
    }

    var headline: String { "\(CommandCatalog.title(for: displaced)) Has No Shortcut" }
    var message: String { "\(chord.displayGlyph) goes to \(winner.token())." }
}

extension KeymapOverrides {
    init(config: GeneralConfig) {
        self = keymapOverrides(keymap: config.keymap, unbound: config.unboundActions)
    }
}
