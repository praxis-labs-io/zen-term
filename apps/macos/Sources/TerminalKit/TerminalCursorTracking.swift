import AppKit
import ZenTermCore

/// The cursor as a terminal last drew it.
public struct TerminalCursor: Equatable {
    /// In the terminal view's own coordinates.
    public var frame: CGRect
    /// The height of the line it is on. An underline cursor's own frame is only as tall as its stroke.
    public var lineHeight: CGFloat
    public var color: Rgb
    /// True while the viewport scrolls, which moves the cursor with its text.
    public var isScrolling: Bool

    public init(frame: CGRect, lineHeight: CGFloat, color: Rgb, isScrolling: Bool = false) {
        self.frame = frame
        self.lineHeight = lineHeight
        self.color = color
        self.isScrolling = isScrolling
    }
}

/// A terminal view that says where its cursor is drawn, so the chrome can animate it across the window.
public protocol TerminalCursorTracking: NSView {
    /// Nil until a cursor has been drawn. A blink or a hidden cursor keeps the last one.
    var drawnCursor: TerminalCursor? { get }

    /// Runs on main when the cursor is drawn somewhere new, or in a new shape or color.
    var onCursorMove: (() -> Void)? { get set }
}
