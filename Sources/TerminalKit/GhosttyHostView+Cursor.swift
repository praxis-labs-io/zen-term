import AppKit

extension GhosttyHostView: TerminalCursorTracking {
    var drawnCursor: TerminalCursor? {
        surfacePtr.flatMap { canvas.drawnCursor(on: $0, scale: backingScale, in: self) }
    }

    var onCursorMove: (() -> Void)? {
        get { canvas.onCursorMove }
        set { canvas.onCursorMove = newValue }
    }
}
