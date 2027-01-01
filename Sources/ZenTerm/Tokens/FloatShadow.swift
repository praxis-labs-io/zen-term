import AppKit
import ZenTermCore

extension FloatShadow {
    static let contextBlurScale = CGFloat(ChromeTheme.tokens.contextBlurScale)

    var offset: NSSize { NSSize(width: 0, height: -drop) }

    static var edge: NSColor { Theme.current.chrome.structural(.hairline) }

    // Black is theme-independent; its strength is solved per theme.
    static func color(_ tier: ShadowTier) -> NSColor {
        NSColor.black.withAlphaComponent(Theme.current.chrome.shadow(tier).alpha)
    }

    // Set via `NSView.shadow`: subtree insertion zeroes `layer.shadow*`.
    static func apply(_ tier: ShadowTier, to view: NSView) {
        view.layer?.masksToBounds = false
        let shadow = NSShadow()
        shadow.shadowColor = color(tier)
        let cast = Theme.current.chrome.shadow(tier)
        shadow.shadowBlurRadius = cast.blur
        shadow.shadowOffset = cast.offset
        view.shadow = shadow
    }
}
