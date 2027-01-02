/// What one terminal surface is asking of you, ranked so every rollup is `max`.
enum SurfaceAttention: Int, Comparable, CaseIterable {
    case idle = 0
    case working = 1
    case completed = 2
    case waiting = 3

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The loudest surface wins its tab, and the loudest tab wins the window.
    static func rollup(_ states: some Sequence<SurfaceAttention>) -> SurfaceAttention {
        states.reduce(.idle, max)
    }
}
