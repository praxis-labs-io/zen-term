import AppKit

/// The cursor as a terminal last drew it.
public struct TerminalCursor: Equatable {
    /// In the terminal view's own coordinates.
    public var frame: CGRect
    public var color: TerminalColor

    public init(frame: CGRect, color: TerminalColor) {
        self.frame = frame
        self.color = color
    }
}

/// A terminal view that says where its cursor is drawn, so the chrome can animate it across the window.
public protocol TerminalCursorTracking: NSView {
    /// Nil until a cursor has been drawn. A blink or a hidden cursor keeps the last one.
    var drawnCursor: TerminalCursor? { get }

    /// Runs on main when the cursor is drawn somewhere new, or in a new shape or color.
    var onCursorMove: (() -> Void)? { get set }
}
