import AppLog

struct KeybindConflict: Equatable {
    let loser: KeyInterceptor.ReservedChord
    let chord: Chord
    let winner: KeyInterceptor.ReservedChord

    /// Only a `keybind =` winner has a line to back out; a float's `key:` is required.
    var isRevertable: Bool {
        if case .toggleToolFloat(let id) = winner { return ToolFloat.isBuiltIn(id) }
        return true
    }

    /// A user float can't accept: `toggle_float:<id>=none` is refused by the assembler.
    var isAcceptable: Bool {
        if case .toggleToolFloat(let id) = loser { return ToolFloat.isBuiltIn(id) }
        return true
    }

    /// Read off the diagnostics so every surface agrees; a conflict with no possible answer is dropped.
    static func all(in config: GeneralConfig) -> [KeybindConflict] {
        config.configDiagnostics.compactMap { diagnostic in
            guard case .keybind(let loser) = diagnostic.scope,
                case .chordTaken(let chord, let winner) = diagnostic.problem
            else { return nil }
            let conflict = KeybindConflict(loser: loser, chord: chord, winner: winner)
            return (conflict.isAcceptable || conflict.isRevertable) ? conflict : nil
        }
    }

    func accepting(_ overrides: KeymapOverrides) -> KeymapOverrides {
        var result = overrides
        result.unbind(loser)
        return result
    }

    /// Drops overrides rather than binding defaults, which would evict whatever else holds those chords.
    func reverting(_ overrides: KeymapOverrides) -> KeymapOverrides {
        var result = overrides
        result.clearOverride(winner)
        return result
    }

    var headline: String { "\(CommandCatalog.title(for: loser)) Has No Shortcut" }

    var message: String { "\(chord.displayGlyph) goes to \(winner.actionToken)." }
}

enum KeybindConflictResolver {
    static func accept(_ conflict: KeybindConflict, completion: @escaping (Bool) -> Void) {
        write(conflict, resolve: conflict.accepting, completion: completion)
    }

    static func revert(_ conflict: KeybindConflict, completion: @escaping (Bool) -> Void) {
        write(conflict, resolve: conflict.reverting, completion: completion)
    }

    private static func write(
        _ conflict: KeybindConflict, resolve: @escaping (KeymapOverrides) -> KeymapOverrides,
        completion: @escaping (Bool) -> Void
    ) {
        AppConfig.write {
            guard KeybindConflict.all(in: .current).contains(conflict) else { return { _ in } }
            let overrides = resolve(KeymapOverrides(config: .current))
            return { try ConfigWriter.apply(keybinds: overrides, configRoot: $0) }
        } completion: { result in
            switch result {
            case .success:
                completion(true)
            case .failure(let error):
                Log.warning(
                    "Keymap: couldn't write the config to resolve a shortcut conflict: "
                        + error.localizedDescription, category: .keybinds)
                completion(false)
            }
        }
    }
}
