import Foundation

enum ShortcutWriter {
    enum Edit: Equatable {
        case bind(Chord)
        case clear
        case reset
    }

    struct Displacement: Equatable {
        let chord: Chord
        let owner: KeyInterceptor.ReservedChord
    }

    struct Failure: Error, Equatable {
        let message: String
    }

    typealias Completion = (Result<Displacement?, Failure>) -> Void

    // A tool float from the config requires a shortcut and has no default.
    static func canRemove(_ action: KeyInterceptor.ReservedChord) -> Bool { configFloatID(action) == nil }

    static func canReset(_ action: KeyInterceptor.ReservedChord, in config: GeneralConfig) -> Bool {
        guard configFloatID(action) == nil else { return false }
        let conflict = KeybindConflict.all(in: config).first { $0.loser == action }
        return conflict.map(\.isRevertable) ?? !isAtDefault(action, in: KeymapOverrides(config: config))
    }

    /// A reset takes a default chord another command holds, since refusing would deadlock a swapped pair. It cannot take
    /// one from a tool float in the config, whose line requires it.
    static func applying(
        _ edit: Edit, to action: KeyInterceptor.ReservedChord, in config: GeneralConfig
    ) throws(Failure) -> (overrides: KeymapOverrides, displaced: Displacement?) {
        var overrides = KeymapOverrides(config: config)
        switch edit {
        case .bind(let chord):
            if let reason = ShortcutCapture.refusal(of: chord, ownAction: action, keymap: config.keymap) {
                throw Failure(message: reason)
            }
            overrides.bind(action, to: [chord])
            return (overrides, nil)
        case .clear:
            overrides.unbind(action)
            return (overrides, nil)
        case .reset:
            let defaults = KeymapDefaults.chords(of: action)
            let held = defaults.filter { chord in config.keymap[chord].flatMap { configFloatID($0) } != nil }
            if let chord = held.first, held.count == defaults.count,
                let reason = ShortcutCapture.refusal(of: chord, ownAction: action, keymap: config.keymap)
            {
                throw Failure(message: reason)
            }
            overrides.bind(action, to: defaults)
            return (overrides, defaultChordConflict(for: action, in: config))
        }
    }

    static func applying(
        _ edit: Edit, toFloat id: String, in config: GeneralConfig
    ) throws(Failure) -> ToolFloat {
        guard var float = config.floats.first(where: { $0.id == id }) else {
            throw Failure(message: "This tool float is no longer in the config.")
        }
        guard case .bind(let chord) = edit else { throw Failure(message: ShortcutCapture.requiredMessage) }
        if let reason = ShortcutCapture.refusal(
            of: chord, ownAction: .toggleToolFloat(id), keymap: config.keymap)
        {
            throw Failure(message: reason)
        }
        float.toggle = chord
        return float
    }

    static func save(
        _ edit: Edit, to action: KeyInterceptor.ReservedChord, completion: @escaping Completion
    ) {
        var displaced: Displacement?
        write {
            if let id = configFloatID(action) {
                let float = try applying(edit, toFloat: id, in: .current)
                return { try ConfigWriter.apply(floatUpserts: [float], configRoot: $0) }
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

    private static func configFloatID(_ action: KeyInterceptor.ReservedChord) -> String? {
        guard case .toggleToolFloat(let id) = action, !ToolFloat.isBuiltIn(id) else { return nil }
        return id
    }

    private static func isAtDefault(
        _ action: KeyInterceptor.ReservedChord, in overrides: KeymapOverrides
    ) -> Bool {
        !overrides.unbound.contains(action)
            && overrides.chords(of: action) == Set(KeymapDefaults.chords(of: action))
    }

    private static func defaultChordConflict(
        for action: KeyInterceptor.ReservedChord, in config: GeneralConfig
    ) -> Displacement? {
        KeymapDefaults.chords(of: action)
            .sorted { $0.configToken < $1.configToken }
            .lazy
            .compactMap { chord -> Displacement? in
                guard let owner = config.keymap[chord], owner != action, configFloatID(owner) == nil else { return nil }
                return Displacement(chord: chord, owner: owner)
            }
            .first
    }
}
