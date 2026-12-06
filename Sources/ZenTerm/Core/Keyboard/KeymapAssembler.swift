import AppLog
import Foundation

enum KeymapAssembler {
    struct Assembled {
        let map: [Chord: KeyInterceptor.ReservedChord]
        /// Excludes actions a displacement left chordless, so the writer never turns a conflict into an unbind.
        let unbound: Set<KeyInterceptor.ReservedChord>
        let diagnostics: [ConfigDiagnostic]
    }

    /// The closures are `@MainActor` because a plain function type erases `KeyboardLayout.canType`'s isolation.
    @MainActor
    static func assemble(
        floats: [ToolFloat], keybinds: [KeybindParser.Line],
        canType: @MainActor (Chord) -> Bool = KeyboardLayout.canType,
        protected: @MainActor () -> Set<Chord> = MenuShortcuts.protected,
        menuOwner: @MainActor (Chord) -> String? = MenuShortcuts.owner
    ) -> Assembled {
        var map = KeymapDefaults.map
        let floatIDs = Set(floats.map(\.id)).union(ToolFloat.builtInIDs)
        var displacements: [Displacement] = []
        let menuChords = protected()

        var requestedUnbinds: [KeyInterceptor.ReservedChord] = []
        var binds: [(Chord, KeyInterceptor.ReservedChord)] = []
        for line in keybinds {
            switch line {
            case .bind(let chord, let action): binds.append((chord, action))
            case .unbind(let action):
                if case .toggleToolFloat(let id) = action, !ToolFloat.isBuiltIn(id) {
                    Log.warning(
                        "GeneralConfig: keybind toggle_float:\(id)=none can't unbind a float. Its "
                            + "chord is the `key:` on its float line: ignored", category: .keybinds)
                    continue
                }
                requestedUnbinds.append(action)
            }
        }

        var typeable: [(Chord, KeyInterceptor.ReservedChord)] = []
        var untypeable: [(Chord, KeyInterceptor.ReservedChord)] = []
        var menuOwned: [(Chord, KeyInterceptor.ReservedChord)] = []
        for bind in binds {
            if menuChords.contains(bind.0) {
                menuOwned.append(bind)
            } else if canType(bind.0) {
                typeable.append(bind)
            } else {
                untypeable.append(bind)
            }
        }
        for (chord, action) in untypeable {
            Log.warning(
                "GeneralConfig: keybind \(action.actionToken)=\(chord.configToken) can't be typed: ignored",
                category: .keybinds)
        }
        for (chord, action) in menuOwned {
            Log.warning(
                "GeneralConfig: keybind \(action.actionToken)=\(chord.configToken) is a menu shortcut: ignored",
                category: .keybinds)
        }

        let reboundActions = typeable.map(\.1)
        map = map.filter { entry in
            !reboundActions.contains(entry.value) && !requestedUnbinds.contains(entry.value)
        }

        func set(_ chord: Chord, _ action: KeyInterceptor.ReservedChord) {
            if let existing = map[chord], existing != action {
                Log.info(
                    "GeneralConfig: chord \(chord.displayGlyph) rebound from \(existing.actionToken) "
                        + "to \(action.actionToken)", category: .keybinds)
                displacements.append(Displacement(chord: chord, loser: existing))
            }
            map[chord] = action
        }

        var menuOwnedFloats: [ToolFloat] = []
        for float in floats where !ToolFloat.isBuiltIn(float.id) {
            if menuChords.contains(float.toggle) {
                menuOwnedFloats.append(float)
                Log.warning(
                    "GeneralConfig: float \(float.id) key \(float.toggle.configToken) is a menu shortcut: ignored",
                    category: .keybinds)
                continue
            }
            set(float.toggle, .toggleToolFloat(float.id))
        }
        for (chord, action) in typeable {
            if case .toggleToolFloat(let id) = action, !floatIDs.contains(id) {
                Log.warning(
                    "GeneralConfig: keybind action toggle_float:\(id) names no configured float: ignored",
                    category: .keybinds)
                continue
            }
            set(chord, action)
        }
        return Assembled(
            map: map,
            unbound: Set(requestedUnbinds.filter { !map.values.contains($0) }),
            diagnostics: diagnostics(for: displacements, in: map) + untypeableDiagnostics(untypeable)
                + menuDiagnostics(menuOwned, floats: menuOwnedFloats, owner: menuOwner)
        )
    }

    @MainActor
    private static func menuDiagnostics(
        _ binds: [(Chord, KeyInterceptor.ReservedChord)], floats: [ToolFloat],
        owner: @MainActor (Chord) -> String?
    ) -> [ConfigDiagnostic] {
        binds.map { chord, action in
            ConfigDiagnostic(
                scope: .keybind(action),
                problem: .menuBind(chord, menuItem: owner(chord)))
        }
            + floats.map { float in
                ConfigDiagnostic(
                    scope: .toolFloatField(id: float.id, label: float.title),
                    problem: .floatMenuKey(float.toggle, menuItem: owner(float.toggle)))
            }
    }

    private static func untypeableDiagnostics(
        _ untypeable: [(Chord, KeyInterceptor.ReservedChord)]
    ) -> [ConfigDiagnostic] {
        untypeable.map { chord, action in
            ConfigDiagnostic(scope: .keybind(action), problem: .unusableBind(chord))
        }
    }

    /// Omits the winner: a later write can retake the chord, so it's read from the finished map.
    private struct Displacement {
        let chord: Chord
        let loser: KeyInterceptor.ReservedChord
    }

    private static func diagnostics(
        for displacements: [Displacement], in map: [Chord: KeyInterceptor.ReservedChord]
    ) -> [ConfigDiagnostic] {
        var seen: [KeyInterceptor.ReservedChord] = []
        return displacements.compactMap { displacement in
            guard !map.values.contains(displacement.loser), !seen.contains(displacement.loser),
                let winner = map[displacement.chord]
            else { return nil }
            seen.append(displacement.loser)
            return ConfigDiagnostic(
                scope: .keybind(displacement.loser),
                problem: .chordTaken(displacement.chord, by: winner))
        }
    }
}
