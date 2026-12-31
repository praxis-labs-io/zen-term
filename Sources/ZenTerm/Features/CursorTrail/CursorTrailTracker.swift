import AppKit
import TerminalKit

// Follows the keyboard through the window: a terminal's cursor, a text field's caret, or the focused row.
final class CursorTrailTracker {
    // A spike switch: with it on, no ghostty cursor shader is loaded.
    static let isEnabled = ProcessInfo.processInfo.environment["ZENTERM_CURSOR_TRAIL"] == "1"

    private unowned let window: HostWindow
    private let trail: CursorTrailView
    private weak var terminal: (any TerminalCursorTracking)?
    private var isOnRow = false
    private var isLeavingChrome = false
    private var isLeavingRow = false
    private var hasPendingFocus = false

    init(window: HostWindow, content: NSView) {
        self.window = window
        trail = CursorTrailView(frame: content.bounds)
        trail.autoresizingMask = [.width, .height]
        content.addSubview(trail)
        window.onFocusChange = { [weak self] in self?.focusChanged() }
    }

    // Focus can pass through several responders in one turn, and a card just mounted has no layout until its end.
    private func focusChanged() {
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
        let wasOnRow = isOnRow
        isOnRow = false
        isLeavingRow = wasOnRow
        window.contentView?.layoutSubtreeIfNeeded()

        if let next = view as? any TerminalCursorTracking {
            terminal = next
            next.onCursorMove = { [weak self] in self?.followTerminal() }
            followTerminal()
        } else if let field = view as? NSTextView {
            trail.move(to: caret(in: field), color: Theme.current.chrome.cursor.nsColor, runner: .coreAnimation)
        } else if let row = view as? ControlView {
            isOnRow = true
            let edge = nearEnd(of: trail.convert(row.bounds, from: row), cornerRadius: row.layer?.cornerRadius ?? 0)
            // A key inside a list answers at once, with no motion.
            if wasOnRow {
                trail.settle(at: edge)
            } else {
                trail.move(
                    to: edge, color: Theme.current.chrome.cursor.nsColor, runner: .coreAnimation, destination: .row,
                    keepsWidth: true)
            }
        } else {
            trail.forget()
        }
    }

    // Nil until the terminal's first frame, and the trail then leaves from where the cursor was before.
    private func followTerminal() {
        guard let terminal, let cursor = terminal.drawnCursor else { return }
        let frame = trail.convert(cursor.frame, from: terminal)
        if window.isKeyWindow, !window.inLiveResize {
            trail.move(
                to: frame, color: cursor.color.nsColor, runner: isLeavingChrome ? .coreAnimation : .displayLink,
                keepsWidth: isLeavingRow)
        } else {
            trail.settle(at: frame)
        }
        isLeavingChrome = false
        isLeavingRow = false
    }

    private func caret(in field: NSTextView) -> CGRect {
        let insertion = NSRange(location: field.selectedRange().location, length: 0)
        var caret = trail.convert(
            window.convertFromScreen(field.firstRect(forCharacterRange: insertion, actualRange: nil)), from: nil)
        if caret.height <= 0 { caret = trail.convert(field.bounds, from: field) }
        caret.size.width = ChromeMetrics.Border.paneFocus
        return caret
    }

    // A square inside the end the trail arrives at. A thin edge would narrow a steep trail to a sliver.
    private func nearEnd(of row: CGRect, cornerRadius: CGFloat) -> CGRect {
        let arrivesFromRight = (trail.resting?.midX ?? row.minX) > row.midX
        let inset = min(cornerRadius, row.height / 4)
        let side = row.height - inset * 2
        return CGRect(
            x: arrivesFromRight ? row.maxX - side : row.minX, y: row.minY + inset, width: side, height: side)
    }
}
