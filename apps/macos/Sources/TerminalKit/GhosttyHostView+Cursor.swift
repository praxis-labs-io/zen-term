import AppKit

extension GhosttyHostView: TerminalCursorTracking {
    var drawnCursor: TerminalCursor? {
        var cursor = surfacePtr.flatMap { canvas.drawnCursor(on: $0, scale: backingScale, in: self) }
        cursor?.isScrolling = scroller.hasJustMoved
        return cursor
    }

    var onCursorMove: (() -> Void)? {
        get { canvas.onCursorMove }
        set { canvas.onCursorMove = newValue }
    }
}
