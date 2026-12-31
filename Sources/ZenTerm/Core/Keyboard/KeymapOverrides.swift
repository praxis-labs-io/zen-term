import Foundation
import ZenTermCore

/// Records deliberate unbinds, which a `[Chord: Action]` map cannot tell apart from defaults.
nonisolated struct KeymapOverrides: Equatable, Sendable {
    var binds: [Chord: KeyAction]
    var unbound: Set<KeyAction>

    init(binds: [Chord: KeyAction] = [:], unbound: Set<KeyAction> = []) {
        self.binds = binds
        self.unbound = unbound
    }

    mutating func bind(_ action: KeyAction, to chords: some Sequence<Chord>) {
        binds = binds.filter { $0.value != action }
        for chord in chords { binds[chord] = action }
        unbound.remove(action)
    }

    mutating func unbind(_ action: KeyAction) {
        binds = binds.filter { $0.value != action }
        unbound.insert(action)
    }

    mutating func clearOverride(_ action: KeyAction) {
        binds = binds.filter { $0.value != action }
        unbound.remove(action)
    }

    func chords(of action: KeyAction) -> Set<Chord> {
        Set(binds.filter { $0.value == action }.map(\.key))
    }

    @MainActor init(config: GeneralConfig) {
        self.init(binds: Self.reserved(in: config.keymap), unbound: config.unboundActions)
    }

    init(defaults: [Chord: KeyAction]) {
        self.init(binds: Self.reserved(in: defaults))
    }

    /// Keeps user float toggles out: their chord lives on the `float =` line.
    private static func reserved(
        in map: [Chord: KeyAction]
    ) -> [Chord: KeyAction] {
        map.filter {
            if case .toggleFloat(let id) = $0.value { return ToolFloat.isBuiltIn(id) }
            return true
        }
    }
}
