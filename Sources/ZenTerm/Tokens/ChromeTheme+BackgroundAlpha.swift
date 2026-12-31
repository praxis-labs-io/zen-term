import AppKit
import TerminalKit
import ZenTermCore

extension ChromeTheme {
    var backdropTint: NSColor {
        frame.nsColor.withAlphaComponent(GeneralConfig.current.backdropAlpha)
    }

    func translucentBackground(over override: TerminalColor?) -> NSColor {
        (override ?? background).nsColor.withAlphaComponent(CGFloat(GeneralConfig.current.backgroundAlpha))
    }
}
