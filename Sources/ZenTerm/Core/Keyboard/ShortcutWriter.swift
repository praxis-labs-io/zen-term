import Foundation
import ZenTermCore

enum ShortcutWriter {
    enum Edit: Equatable {
        case bind(KeyChord)
        case take(KeyChord, from: KeyAction)
        case clear
        case reset
    }

    struct Displacement: Equatable {
        let chord: KeyChord
        let owner: KeyAction
    }

    nonisolated struct Failure: Error, Equatable {
        let message: String
    }

    private static let floatGone = Failure(message: ToolFloatConfigWriter.goneMessage)

    typealias Completion = (Result<Displacement?, Failure>) -> Void

    // A tool float from the config requires a shortcut and has no default.
    static func canRemove(_ action: KeyAction) -> Bool { configFloatID(action) == nil }

    static func canReset(_ action: KeyAction, in config: GeneralConfig) -> Bool {
        guard configFloatID(action) == nil else { return false }
        let conflict = KeymapConflict.all(in: config).first { $0.displaced == action }
        return conflict?.canRevert() ?? !isAtDefault(action, in: config)
    }

    /// A reset takes a default chord another command holds, since refusing would deadlock a swapped pair. It cannot take
    /// one a tool float's line names, so a command whose `keybind =` beats that float keeps it.
    static func applying(
        _ edit: Edit, to action: KeyAction, in config: GeneralConfig
    ) throws(Failure) -> (overrides: KeymapOverrides, displaced: Displacement?) {
        let overrides = KeymapOverrides(config: config)
        switch edit {
        case .bind(let chord):
            if let reason = ShortcutCapture.refusal(of: chord, ownAction: action, keymap: config.keymap) {
                throw Failure(message: reason)
            }
            guard KeyboardLayout.canType(chord) else { throw Failure(message: ShortcutCapture.unwritableMessage) }
            return (overrides.binding(action: action, chords: [chord]), nil)
        case .take(let chord, from: let owner):
            let currentOwner = config.keymap[chord]
            if let currentOwner, currentOwner != action {
                guard currentOwner == owner, canRemove(currentOwner) else {
                    throw Failure(message: ShortcutCapture.takenMessage(chord, by: currentOwner))
                }
            }
            if let reason = ShortcutCapture.refusal(of: chord, ownAction: action, keymap: [:]) {
                throw Failure(message: reason)
            }
            guard KeyboardLayout.canType(chord) else { throw Failure(message: ShortcutCapture.unwritableMessage) }
            guard currentOwner == owner else {
                return (overrides.binding(action: action, chords: [chord]), nil)
            }
            let remaining = overrides.binds.chords(of: owner).filter { $0 != chord }
            let released =
                remaining.isEmpty
                ? overrides.unbinding(action: owner) : overrides.binding(action: owner, chords: remaining)
            return (released.binding(action: action, chords: [chord]), .init(chord: chord, owner: owner))
        case .clear:
            return (overrides.unbinding(action: action), nil)
        case .reset:
            let defaults = DefaultShortcuts.map.chords(of: action)
            let held = defaults.compactMap { chord in floatHolding(chord, in: config).map { (chord, $0) } }
            if let (chord, float) = held.first, held.count == defaults.count {
                throw Failure(message: ShortcutCapture.takenMessage(chord, by: float))
            }
            let outOfReach = held.map(\.0).filter { overrides.binds[$0] != nil && overrides.binds[$0] != action }
            let reached = defaults.filter { !outOfReach.contains($0) }
            return (
                overrides.binding(action: action, chords: reached), defaultChordConflict(for: action, in: config)
            )
        }
    }

    static func floatChord(for edit: Edit, of id: String, in config: GeneralConfig) throws(Failure) -> KeyChord {
        guard config.floats.contains(where: { $0.id == id }) else { throw floatGone }
        guard case .bind(let chord) = edit else { throw Failure(message: ShortcutCapture.requiredMessage) }
        guard chord.key != "\"" else { throw Failure(message: ShortcutCapture.unwritableMessage) }
        if let reason = ShortcutCapture.refusal(
            of: chord, ownAction: .toggleFloat(id), keymap: config.keymap)
        {
            throw Failure(message: reason)
        }
        return chord
    }

    static func save(
        _ edit: Edit, to action: KeyAction, completion: @escaping Completion
    ) {
        var displaced: Displacement?
        write {
            if let id = configFloatID(action) {
                let chord = try floatChord(for: edit, of: id, in: .current)
                return { [floatGone] in
                    guard try ConfigWriter.setField("key", to: chord.configToken, ofFloat: id, configRoot: $0)
                    else { throw floatGone }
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
            let overrides = keymapOverrides(keymap: DefaultShortcuts.map, unbound: [])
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

    private static func configFloatID(_ action: KeyAction) -> String? {
        guard case .toggleFloat(let id) = action, !ToolFloat.isBuiltIn(id) else { return nil }
        return id
    }

    // Reads the float's own line: a `keybind =` that beats it now may be gone once the reset is written.
    private static func floatHolding(_ chord: KeyChord, in config: GeneralConfig) -> KeyAction? {
        if let owner = config.keymap[chord], configFloatID(owner) != nil { return owner }
        return config.floats.first { $0.toggle == chord }.map { .toggleFloat($0.id) }
    }

    private static func isAtDefault(_ action: KeyAction, in config: GeneralConfig) -> Bool {
        !config.unboundActions.contains(action)
            && config.keymap.chords(of: action) == DefaultShortcuts.map.chords(of: action)
    }

    private static func defaultChordConflict(
        for action: KeyAction, in config: GeneralConfig
    ) -> Displacement? {
        DefaultShortcuts.map.chords(of: action)
            .lazy
            .compactMap { chord -> Displacement? in
                guard let owner = config.keymap[chord], owner != action, floatHolding(chord, in: config) == nil
                else { return nil }
                return Displacement(chord: chord, owner: owner)
            }
            .first
    }
}
