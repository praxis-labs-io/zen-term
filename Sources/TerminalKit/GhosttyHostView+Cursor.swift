import AppKit

extension GhosttyHostView: TerminalCursorTracking {
    var drawnCursor: TerminalCursor? {
        canvas.drawnCursor(scale: backingScale).map { .init(frame: convert($0.frame, from: canvas), color: $0.color) }
    }

    var onCursorMove: (() -> Void)? {
        get { canvas.onCursorMove }
        set { canvas.onCursorMove = newValue }
    }
}
