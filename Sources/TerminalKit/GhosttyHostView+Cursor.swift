import AppKit

extension GhosttyHostView: TerminalCursorTracking {
    var drawnCursor: TerminalCursor? {
        guard let cursorPixels else { return nil }
        let scale = backingScale
        let pixels = cursorPixels.rect
        let onCanvas = CGRect(
            x: pixels.minX / scale, y: canvas.bounds.height - pixels.maxY / scale, width: pixels.width / scale,
            height: pixels.height / scale)
        return TerminalCursor(frame: canvas.convert(onCanvas, to: self), color: cursorPixels.color)
    }
}
