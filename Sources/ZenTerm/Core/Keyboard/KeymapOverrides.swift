import Foundation

/// Records deliberate unbinds, which a `[Chord: Action]` map cannot tell apart from defaults.
nonisolated struct KeymapOverrides: Equatable, Sendable {
    var binds: [Chord: ReservedChord]
    var unbound: Set<ReservedChord>

    init(binds: [Chord: ReservedChord] = [:], unbound: Set<ReservedChord> = []) {
        self.binds = binds
        self.unbound = unbound
    }

    mutating func bind(_ action: ReservedChord, to chords: some Sequence<Chord>) {
        binds = binds.filter { $0.value != action }
        for chord in chords { binds[chord] = action }
        unbound.remove(action)
    }

    mutating func unbind(_ action: ReservedChord) {
        binds = binds.filter { $0.value != action }
        unbound.insert(action)
    }

    mutating func clearOverride(_ action: ReservedChord) {
        binds = binds.filter { $0.value != action }
        unbound.remove(action)
    }

    func chords(of action: ReservedChord) -> Set<Chord> {
        Set(binds.filter { $0.value == action }.map(\.key))
    }

    @MainActor init(config: GeneralConfig) {
        self.init(binds: Self.reserved(in: config.keymap), unbound: config.unboundActions)
    }

    init(defaults: [Chord: ReservedChord]) {
        self.init(binds: Self.reserved(in: defaults))
    }

    /// Keeps user float toggles out: their chord lives on the `float =` line.
    private static func reserved(
        in map: [Chord: ReservedChord]
    ) -> [Chord: ReservedChord] {
        map.filter {
            if case .toggleToolFloat(let id) = $0.value { return ToolFloat.isBuiltIn(id) }
            return true
        }
    }
}
