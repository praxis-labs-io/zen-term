import AppKit
internal import GhosttyKit

// Reads the screen synchronously on main: libghostty calls must run there, and it is a cached memory copy.
extension GhosttyHostView {
    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }

    override func accessibilityHelp() -> String? { "Terminal content area" }

    override func accessibilityValue() -> Any? { accessibilitySnapshot().value }

    override func accessibilitySelectedTextRange() -> NSRange { accessibilitySnapshot().selectedRange }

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

    override func accessibilityVisibleCharacterRange() -> NSRange { accessibilitySnapshot().visibleRange }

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
        let grid = owner?.grid
        if let cache = accessibilitySnapshotCache, now - cache.fetchedAt < .milliseconds(500),
            cache.snapshot.isCurrent(for: grid)
        {
            return cache.snapshot
        }
        let snapshot = AccessibilityTextSnapshot(readScreenText() ?? "", grid: grid)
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
