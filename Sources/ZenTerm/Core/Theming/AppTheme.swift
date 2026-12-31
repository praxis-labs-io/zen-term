import TerminalKit
import ZenTermCore

struct AppTheme: Equatable {
    let terminal: TerminalTheme
    let chrome: ChromeTheme
    let themeAccent: AccentSlot

    /// Paints the accent cursor and the selection and search colors back onto `terminal`.
    init(terminal: TerminalTheme, accent: AccentSlot? = nil, themeAccent: AccentSlot = .themeDefault) {
        let chrome = ChromeThemeDeriver.derive(from: terminal, accent: accent ?? themeAccent)
        self.chrome = chrome
        self.terminal = ChromeThemeDeriver.withHighlightColors(terminal, chrome: chrome)
        self.themeAccent = themeAccent
    }

    init(terminal: TerminalTheme, chrome: ChromeTheme) {
        self.terminal = ChromeThemeDeriver.withHighlightColors(terminal, chrome: chrome)
        self.chrome = chrome
        self.themeAccent = chrome.accentSlot
    }
}
