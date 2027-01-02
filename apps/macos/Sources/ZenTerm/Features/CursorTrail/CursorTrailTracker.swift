import AppKit
import TerminalKit

// Follows the cursor between terminals and text fields. A focused control has no cursor, so it ends the trail.
final class CursorTrailTracker {
    private unowned let window: HostWindow
    private let trail: CursorTrailView
    private weak var terminal: (any TerminalCursorTracking)?
    private var isLeavingChrome = false
    private var hasPendingFocus = false

    // The trail goes over the panes and under the cards.
    init(window: HostWindow, content: NSView, above panes: NSView) {
        self.window = window
        trail = CursorTrailView(frame: content.bounds)
        trail.autoresizingMask = [.width, .height]
        content.addSubview(trail, positioned: .above, relativeTo: panes)
        focusChanged()
    }

    func remove() {
        terminal?.onCursorMove = nil
        trail.removeFromSuperview()
    }

    // Focus can pass through several responders in one turn, and a card just mounted has no layout until its end.
    func focusChanged() {
        guard !hasPendingFocus else { return }
        hasPendingFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasPendingFocus = false
            self.followFocus()
        }
    }

    private func followFocus() {
        // The window holds the keyboard between two views, so the trail waits for the next one.
        guard let view = window.firstResponder as? NSView, view !== window.contentView else { return }
        terminal?.onCursorMove = nil
        isLeavingChrome = terminal == nil
        terminal = nil
        window.contentView?.layoutSubtreeIfNeeded()

        if let next = view as? any TerminalCursorTracking {
            terminal = next
            next.onCursorMove = { [weak self] in self?.followTerminal() }
            followTerminal()
        } else if let field = view as? NSTextView {
            let caret = caret(in: field)
            trail.move(
                to: caret, lineHeight: caret.height, color: Theme.current.chrome.cursor.nsColor, runner: .coreAnimation)
        } else {
            trail.forget()
        }
    }

    // Nil until the terminal's first frame, and the trail then leaves from where the cursor was before.
    private func followTerminal() {
        guard let terminal, let cursor = terminal.drawnCursor else { return }
        let frame = trail.convert(cursor.frame, from: terminal)
        if window.isKeyWindow, !window.inLiveResize, !cursor.isScrolling {
            trail.move(
                to: frame, lineHeight: cursor.lineHeight, color: cursor.color.nsColor,
                runner: isLeavingChrome ? .coreAnimation : .displayLink)
        } else {
            trail.settle(at: frame)
        }
        isLeavingChrome = false
    }

    private func caret(in field: NSTextView) -> CGRect {
        let insertion = NSRange(location: field.selectedRange().location, length: 0)
        var caret = trail.convert(
            window.convertFromScreen(field.firstRect(forCharacterRange: insertion, actualRange: nil)), from: nil)
        if caret.height <= 0 { caret = trail.convert(field.bounds, from: field) }
        caret.size.width = ChromeMetrics.Border.paneFocus
        return caret
    }
}
