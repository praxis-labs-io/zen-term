import AppKit

// Covers a pane card or a tab chip inside the titlebar, where a press moves the window whatever the content under it answers.
final class TitlebarStillView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
