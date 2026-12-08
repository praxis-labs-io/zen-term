// The tests a surface or a process is blamed on: the one that made it, or every one running when no identity reached it.
struct LeakBlame: Hashable, Sendable {
    let suspects: Set<Int>
    let isAttributed: Bool
}
