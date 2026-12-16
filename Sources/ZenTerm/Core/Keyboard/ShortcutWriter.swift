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

    static func canReset(_ action: KeyInterceptor.ReservedChord, in config: GeneralConfig) -> Bool {
        let conflict = KeybindConflict.all(in: config).first { $0.loser == action }
        return conflict.map(\.isRevertable) ?? !isAtDefault(action, in: KeymapOverrides(config: config))
    }

    /// A reset takes an occupied default chord, since refusing would deadlock a swapped pair.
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
            overrides.bind(action, to: KeymapDefaults.chords(of: action))
            return (overrides, defaultChordConflict(for: action, in: config))
        }
    }

    static func save(
        _ edit: Edit, to action: KeyInterceptor.ReservedChord, completion: @escaping Completion
    ) {
        var displaced: Displacement?
        write {
            let change = try applying(edit, to: action, in: .current)
            displaced = change.displaced
            return change.overrides
        } completion: { result in
            completion(result.map { displaced })
        }
    }

    static func resetAll(completion: @escaping Completion) {
        write {
            KeymapOverrides(defaults: KeymapDefaults.map)
        } completion: { result in
            completion(result.map { nil })
        }
    }

    private static func write(
        _ makeOverrides: @escaping () throws -> KeymapOverrides,
        completion: @escaping (Result<Void, Failure>) -> Void
    ) {
        AppConfig.write {
            do {
                let overrides = try makeOverrides()
                return { try ConfigWriter.apply(keybinds: overrides, configRoot: $0) }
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
                guard let owner = config.keymap[chord], owner != action else { return nil }
                return Displacement(chord: chord, owner: owner)
            }
            .first
    }
}
