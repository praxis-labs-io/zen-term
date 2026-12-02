import AppKit
import GhosttyKit

// Reads the screen synchronously on main: libghostty calls must run there, and it is a cached memory copy.
extension GhosttyHostView {
    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }

    override func accessibilityHelp() -> String? { "Terminal content area" }

    override func accessibilityValue() -> Any? { accessibilitySnapshot().value }

    override func accessibilitySelectedTextRange() -> NSRange { selectedRange() }

    override func accessibilitySelectedText() -> String? {
        guard let surfacePtr else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(surfacePtr, &text) else { return nil }
        defer { ghostty_surface_free_text(surfacePtr, &text) }
        guard let ptr = text.text else { return nil }
        let selection = String(cString: ptr)
        return selection.isEmpty ? nil : selection
    }

    override func accessibilityNumberOfCharacters() -> Int { accessibilitySnapshot().length }

    // The value holds the whole history; the visible part is its tail from the viewport's top row.
    override func accessibilityVisibleCharacterRange() -> NSRange {
        let snapshot = accessibilitySnapshot()
        guard let grid = owner?.grid, let lastRow = grid.row(grid.rowCount - 1) else {
            return NSRange(location: 0, length: snapshot.length)
        }
        let lastColumn = max(lastRow.cells.count - 1, 0)
        let top = TerminalGridPoint(row: grid.viewportTop, column: 0)
        let viewportBottom = grid.viewportTop + grid.rowCount - grid.screenTop - 1
        guard
            let fromTop = grid.text(from: top, to: TerminalGridPoint(row: grid.rowCount - 1, column: lastColumn)),
            let visible = grid.text(from: top, to: TerminalGridPoint(row: viewportBottom, column: lastColumn))
        else { return NSRange(location: 0, length: snapshot.length) }
        let location = max(snapshot.length - (fromTop as NSString).length, 0)
        return NSRange(location: location, length: min((visible as NSString).length, snapshot.length - location))
    }

    override func accessibilityLine(for index: Int) -> Int {
        accessibilitySnapshot().line(containing: index)
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        accessibilitySnapshot().range(ofLine: line) ?? NSRange(location: NSNotFound, length: 0)
    }

    // Clients probe stale ranges up to NSNotFound, where `NSMaxRange` would overflow past the bounds check.
    override func accessibilityString(for range: NSRange) -> String? {
        let contents = accessibilitySnapshot().value as NSString
        guard range.location >= 0, range.length >= 0,
            range.location <= contents.length,
            range.length <= contents.length - range.location
        else { return nil }
        return contents.substring(with: range)
    }

    // ghostty returns a +1 CTFont, released here after the attribute retains it.
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let plain = accessibilityString(for: range) else { return nil }
        var attributes: [NSAttributedString.Key: Any] = [:]
        if let surfacePtr, let fontRaw = ghostty_surface_quicklook_font(surfacePtr) {
            let font = Unmanaged<CTFont>.fromOpaque(fontRaw)
            attributes[.font] = font.takeUnretainedValue()
            font.release()
        }
        return NSAttributedString(string: plain, attributes: attributes)
    }

    // Cached 500ms because VoiceOver asks value, count, range and line in one burst.
    private func accessibilitySnapshot() -> AccessibilityTextSnapshot {
        let now = ContinuousClock.now
        if let cache = accessibilitySnapshotCache, now - cache.fetchedAt < .milliseconds(500) {
            return cache.snapshot
        }
        let snapshot = AccessibilityTextSnapshot(readScreenText() ?? "")
        accessibilitySnapshotCache = (snapshot, now)
        return snapshot
    }

    func readScreenText() -> String? {
        guard let surfacePtr else { return nil }
        var text = ghostty_text_s()
        let wholeScreen = ghostty_selection_s(
            top_left: ghostty_point_s(
                tag: GHOSTTY_POINT_SCREEN, coord: GHOSTTY_POINT_COORD_TOP_LEFT, x: 0, y: 0),
            bottom_right: ghostty_point_s(
                tag: GHOSTTY_POINT_SCREEN, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0),
            rectangle: false)
        guard ghostty_surface_read_text(surfacePtr, wholeScreen, &text) else { return nil }
        defer { ghostty_surface_free_text(surfacePtr, &text) }
        guard let ptr = text.text else { return nil }
        return String(cString: ptr)
    }
}
