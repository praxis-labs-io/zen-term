import ZenTermCore

enum NavGuard {
    /// An open float passes Ctrl-nav through regardless of vim: pane nav is swallowed while a modal float is up.
    static func shouldPassThrough(
        chord: Chord, action: KeyAction, focusedPaneIsVim: Bool,
        toolFloatIsOpen: Bool
    ) -> Bool {
        guard focusedPaneIsVim || toolFloatIsOpen, chord.control, !chord.command else { return false }
        switch action {
        case .command(.navLeft), .command(.navRight), .command(.navUp), .command(.navDown): return true
        default: return false
        }
    }
}
