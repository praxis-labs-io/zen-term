import AppKit
internal import GhosttyKit

// Never sets `wantsLayer`: libghostty attaches its own Metal layer, making this view layer-hosting. Its host takes
// every event, so a pointer over the drawing still reaches the pane.
final class GhosttyCanvasView: NSView {
    var onCursorMove: (() -> Void)?
    // In pixels from the drawing's top left, as the renderer reports it.
    private var cursorPixels: (rect: CGRect, color: TerminalColor)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(at frame: CGRect) {
        guard self.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        CATransaction.commit()
    }

    // Measured from the top left, as libghostty takes it.
    func point(_ locationInWindow: NSPoint) -> CGPoint {
        let point = convert(locationInWindow, from: nil)
        return CGPoint(x: point.x, y: bounds.height - point.y)
    }

    func cursorDrawn(_ cursor: ghostty_action_cursor_moved_s) {
        cursorPixels = (
            CGRect(
                x: CGFloat(cursor.x), y: CGFloat(cursor.y), width: CGFloat(cursor.width),
                height: CGFloat(cursor.height)),
            TerminalColor(red: cursor.r, green: cursor.g, blue: cursor.b)
        )
        onCursorMove?()
    }

    func drawnCursor(on surfacePtr: ghostty_surface_t, scale: CGFloat, in view: NSView) -> TerminalCursor? {
        guard let cursorPixels else { return nil }
        let pixels = cursorPixels.rect
        let frame = CGRect(
            x: pixels.minX / scale, y: bounds.height - pixels.maxY / scale, width: pixels.width / scale,
            height: pixels.height / scale)
        return TerminalCursor(
            frame: view.convert(frame, from: self),
            lineHeight: CGFloat(ghostty_surface_size(surfacePtr).cell_height_px) / scale, color: cursorPixels.color)
    }
}
