import AppKit

/// Paints a card's padding ring while translucent, so the terminal background is not painted twice.
final class RingFillView: NSView {
    var color: NSColor = .clear { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    /// Left bare, or nil to paint the whole card. Its frame is read at draw time because the host lays out before the
    /// terminal settles.
    weak var contentView: NSView?

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(
            roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        if let contentView { path.append(NSBezierPath(rect: convert(contentView.bounds, from: contentView))) }
        path.windingRule = .evenOdd
        color.setFill()
        path.fill()
    }
}
