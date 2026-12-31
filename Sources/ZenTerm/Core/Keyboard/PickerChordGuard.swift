import ZenTermCore

/// `KeyInterceptor.resolve` consumes keymap chords before the picker check, so ⌥⏎ would never reach a TUI.
enum PickerChordGuard {
    static func shouldPassThrough(
        action: KeyAction, repoPickerIsOpen: Bool, sidebarHasFocus: Bool
    ) -> Bool {
        switch action {
        case .command(.createWorktree): return !repoPickerIsOpen && !sidebarHasFocus
        case .command(.removeWorktree): return !repoPickerIsOpen
        default: return false
        }
    }
}
