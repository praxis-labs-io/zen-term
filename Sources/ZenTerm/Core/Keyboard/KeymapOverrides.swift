import Foundation

/// Records deliberate unbinds, which a `[Chord: Action]` map cannot tell apart from defaults.
nonisolated struct KeymapOverrides: Equatable, Sendable {
    var binds: [Chord: KeyInterceptor.ReservedChord]
    var unbound: Set<KeyInterceptor.ReservedChord>

    init(binds: [Chord: KeyInterceptor.ReservedChord] = [:], unbound: Set<KeyInterceptor.ReservedChord> = []) {
        self.binds = binds
        self.unbound = unbound
    }

    mutating func bind(_ action: KeyInterceptor.ReservedChord, to chords: some Sequence<Chord>) {
        binds = binds.filter { $0.value != action }
        for chord in chords { binds[chord] = action }
        unbound.remove(action)
    }

    mutating func unbind(_ action: KeyInterceptor.ReservedChord) {
        binds = binds.filter { $0.value != action }
        unbound.insert(action)
    }

    mutating func clearOverride(_ action: KeyInterceptor.ReservedChord) {
        binds = binds.filter { $0.value != action }
        unbound.remove(action)
    }

    func chords(of action: KeyInterceptor.ReservedChord) -> Set<Chord> {
        Set(binds.filter { $0.value == action }.map(\.key))
    }

    @MainActor init(config: GeneralConfig) {
        self.init(binds: Self.reserved(in: config.keymap), unbound: config.unboundActions)
    }

    init(defaults: [Chord: KeyInterceptor.ReservedChord]) {
        self.init(binds: Self.reserved(in: defaults))
    }

    /// Keeps user float toggles out: their chord lives on the `float =` line.
    private static func reserved(
        in map: [Chord: KeyInterceptor.ReservedChord]
    ) -> [Chord: KeyInterceptor.ReservedChord] {
        map.filter {
            if case .toggleToolFloat(let id) = $0.value { return ToolFloat.isBuiltIn(id) }
            return true
        }
    }
}
