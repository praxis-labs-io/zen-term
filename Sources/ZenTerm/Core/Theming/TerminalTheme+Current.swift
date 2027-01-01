import TerminalKit
import ZenTermCore

extension TerminalTheme {
    static var current: TerminalTheme {
        let general = GeneralConfig.current
        return TerminalTheme(
            fontName: general.fontName, fontSize: general.fontSize, colors: Theme.current.terminal)
    }
}
