import TerminalKit
import ZenTermCore

/// Reads nothing from `Theme`, so the dependency on it stays one-way.
extension GeneralConfig {
    static let builtIn = defaultConfig(platform: .mac)

    /// Starts at `builtIn` because a lazy loading default would run a main-thread-only call on any thread.
    static var current: GeneralConfig { AppConfig.state.general }

    // A tab bar at the top lines up with the window buttons, so they always show beside it.
    var showsWindowButtons: Bool { windowChrome || tabBarPosition == .top }

    var terminalBehavior: TerminalBehavior {
        TerminalBehavior(
            cursorStyle: TerminalBehavior.CursorStyle(cursorStyle), cursorBlink: cursorBlink,
            cursorThickness: Int(cursorThickness), optionAsAlt: optionAsAlt, fontThicken: fontThicken,
            scrollMultiplier: scrollMultiplier, cursorShader: cursorShader, backgroundAlpha: backgroundAlpha)
    }
}

extension TerminalBehavior.CursorStyle {
    fileprivate init(_ style: CursorStyle) {
        switch style {
        case .block: self = .block
        case .bar: self = .bar
        case .underline: self = .underline
        }
    }
}
