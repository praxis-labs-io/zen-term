import AppKit
import TerminalKit

extension ChromeTheme {
    var backdropTint: NSColor {
        background.nsColor.withAlphaComponent(GeneralConfig.current.backdropAlpha)
    }

    func translucentBackground(over override: TerminalColor?) -> NSColor {
        (override ?? background).nsColor.withAlphaComponent(CGFloat(GeneralConfig.current.backgroundAlpha))
    }
}
