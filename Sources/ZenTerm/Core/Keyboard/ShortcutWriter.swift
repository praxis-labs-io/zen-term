import Foundation

enum ShortcutWriter {
    enum Edit: Equatable {
        case bind(Chord)
        case take(Chord, from: ReservedChord)
        case clear
        case reset
    }

    struct Displacement: Equatable {
        let chord: Chord
        let owner: ReservedChord
    }

    nonisolated struct Failure: Error, Equatable {
        let message: String
    }

    private static let floatGone = Failure(message: "This tool float is no longer in the config.")

    typealias Completion = (Result<Displacement?, Failure>) -> Void

    // A tool float from the config requires a shortcut and has no default.
    static func canRemove(_ action: ReservedChord) -> Bool { configFloatID(action) == nil }

    static func canReset(_ action: ReservedChord, in config: GeneralConfig) -> Bool {
        guard configFloatID(action) == nil else { return false }
        let conflict = KeybindConflict.all(in: config).first { $0.loser == action }
        return conflict.map(\.isRevertable) ?? !isAtDefault(action, in: KeymapOverrides(config: config))
    }

    /// A reset takes a default chord another command holds, since refusing would deadlock a swapped pair. It cannot take
    /// one a tool float's line names, so a command whose `keybind =` beats that float keeps it.
    static func applying(
        _ edit: Edit, to action: ReservedChord, in config: GeneralConfig
    ) throws(Failure) -> (overrides: KeymapOverrides, displaced: Displacement?) {
        var overrides = KeymapOverrides(config: config)
        switch edit {
        case .bind(let chord):
            if let reason = ShortcutCapture.refusal(of: chord, ownAction: action, keymap: config.keymap) {
                throw Failure(message: reason)
            }
            guard KeyboardLayout.canType(chord) else { throw Failure(message: ShortcutCapture.unwritableMessage) }
            overrides.bind(action, to: [chord])
            return (overrides, nil)
        case .take(let chord, from: let owner):
            let currentOwner = config.keymap[chord]
            if let currentOwner, currentOwner != action {
                guard currentOwner == owner, ShortcutCapture.canDisplace(currentOwner) else {
                    throw Failure(message: ShortcutCapture.takenMessage(chord, by: currentOwner))
                }
            }
            if let reason = ShortcutCapture.refusal(
                of: chord, ownAction: action, keymap: config.keymap.filter { $0.key != chord }
            ) {
                throw Failure(message: reason)
            }
            guard KeyboardLayout.canType(chord) else { throw Failure(message: ShortcutCapture.unwritableMessage) }
            guard currentOwner == owner else {
                overrides.bind(action, to: [chord])
                return (overrides, nil)
            }
            let remaining = config.keymap.compactMap { key, value in
                value == owner && key != chord ? key : nil
            }
            overrides.unbind(owner)
            if !remaining.isEmpty { overrides.bind(owner, to: remaining) }
            overrides.bind(action, to: [chord])
            return (overrides, .init(chord: chord, owner: owner))
        case .clear:
            overrides.unbind(action)
            return (overrides, nil)
        case .reset:
            let defaults = KeymapDefaults.chords(of: action)
            let held = defaults.compactMap { chord in floatHolding(chord, in: config).map { (chord, $0) } }
            if let (chord, float) = held.first, held.count == defaults.count {
                throw Failure(message: ShortcutCapture.takenMessage(chord, by: float))
            }
            let outOfReach = held.map(\.0).filter { overrides.binds[$0] != nil && overrides.binds[$0] != action }
            overrides.bind(action, to: defaults.filter { !outOfReach.contains($0) })
            return (overrides, defaultChordConflict(for: action, in: config))
        }
    }

    static func floatChord(for edit: Edit, of id: String, in config: GeneralConfig) throws(Failure) -> Chord {
        guard config.floats.contains(where: { $0.id == id }) else { throw floatGone }
        guard case .bind(let chord) = edit else { throw Failure(message: ShortcutCapture.requiredMessage) }
        guard chord.key != "\"" else { throw Failure(message: ShortcutCapture.unwritableMessage) }
        if let reason = ShortcutCapture.refusal(
            of: chord, ownAction: .toggleToolFloat(id), keymap: config.keymap)
        {
            throw Failure(message: reason)
        }
        return chord
    }

    static func save(
        _ edit: Edit, to action: ReservedChord, completion: @escaping Completion
    ) {
        var displaced: Displacement?
        write {
            if let id = configFloatID(action) {
                let chord = try floatChord(for: edit, of: id, in: .current)
                return { [floatGone] in
                    guard try ConfigWriter.setKey(chord, ofFloat: id, configRoot: $0) else { throw floatGone }
                }
            }
            let change = try applying(edit, to: action, in: .current)
            displaced = change.displaced
            return { try ConfigWriter.apply(keybinds: change.overrides, configRoot: $0) }
        } completion: { result in
            completion(result.map { displaced })
        }
    }

    static func resetAll(completion: @escaping Completion) {
        write {
            let overrides = KeymapOverrides(defaults: KeymapDefaults.map)
            return { try ConfigWriter.apply(keybinds: overrides, configRoot: $0) }
        } completion: { result in
            completion(result.map { nil })
        }
    }

    private static func write(
        _ prepare: @escaping () throws -> @Sendable (URL) throws -> Void,
        completion: @escaping (Result<Void, Failure>) -> Void
    ) {
        AppConfig.write {
            do {
                return try prepare()
            } catch {
                return { _ in throw error }
            }
        } completion: { result in
            completion(
                result.mapError { error in
                    error as? Failure ?? Failure(message: "Couldn't write config: \(error.localizedDescription)")
                })
        }
    }

    private static func configFloatID(_ action: ReservedChord) -> String? {
        guard case .toggleToolFloat(let id) = action, !ToolFloat.isBuiltIn(id) else { return nil }
        return id
    }

    // Reads the float's own line: a `keybind =` that beats it now may be gone once the reset is written.
    private static func floatHolding(_ chord: Chord, in config: GeneralConfig) -> ReservedChord? {
        if let owner = config.keymap[chord], configFloatID(owner) != nil { return owner }
        return config.floats.first { $0.toggle == chord }.map { .toggleToolFloat($0.id) }
    }

    private static func isAtDefault(
        _ action: ReservedChord, in overrides: KeymapOverrides
    ) -> Bool {
        !overrides.unbound.contains(action)
            && overrides.chords(of: action) == Set(KeymapDefaults.chords(of: action))
    }

    private static func defaultChordConflict(
        for action: ReservedChord, in config: GeneralConfig
    ) -> Displacement? {
        KeymapDefaults.chords(of: action)
            .sorted { $0.configToken < $1.configToken }
            .lazy
            .compactMap { chord -> Displacement? in
                guard let owner = config.keymap[chord], owner != action, floatHolding(chord, in: config) == nil
                else { return nil }
                return Displacement(chord: chord, owner: owner)
            }
            .first
    }
}
