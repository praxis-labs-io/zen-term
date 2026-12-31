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

    var toast: ToastContent { ToastContent(variant: .warning, title: headline, message: message) }

    @MainActor func toastActions(revert: @escaping () -> Void, accept: @escaping () -> Void) -> [ToastAction] {
        var actions: [ToastAction] = []
        if canRevert() { actions.append(ToastAction(title: "Revert", kind: .cancel, run: revert)) }
        if canAccept() { actions.append(ToastAction(title: "Accept", kind: .primary, run: accept)) }
        return actions
    }
}

extension KeymapOverrides {
    init(config: GeneralConfig) {
        self = keymapOverrides(keymap: config.keymap, unbound: config.unboundActions)
    }
}
