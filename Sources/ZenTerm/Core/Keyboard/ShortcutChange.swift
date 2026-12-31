import ZenTermCore

nonisolated struct ShortcutChange: Equatable {
    let action: KeyAction
    let old: KeyChord?
    let new: KeyChord?
}
