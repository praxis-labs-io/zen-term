import AppKit
import TerminalKit

extension TerminalColor {
    /// This color at an alpha the caller owns, such as the background alpha config or a veil's recession.
    func nsColor(alpha: CGFloat) -> NSColor { nsColor.withAlphaComponent(alpha) }
}
