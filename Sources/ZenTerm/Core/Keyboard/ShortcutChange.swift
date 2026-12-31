import ZenTermCore

nonisolated struct ShortcutChange: Equatable {
    let action: KeyAction
    let old: Chord?
    let new: Chord?
}
