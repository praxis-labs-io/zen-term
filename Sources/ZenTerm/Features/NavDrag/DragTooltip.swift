import CoreGraphics

// What the tooltip under a drag names, the pane, tab or workspace in hand, and where it sits.
struct DragTooltip: Equatable {
    var process: ProcessIcon?
    var title: String
    var detail: String?

    // What the header shows after the name: a terminal's path, or a page's address less the part that is its name.
    static func detail(of content: PaneHeader.Content, after title: String) -> String? {
        let shown = content.address.map { $0.name == title ? $0.folder + $0.detail : $0.shown() } ?? content.path
        return shown.flatMap { $0.isEmpty ? nil : $0 }
    }

    // Centered below the pointer, clear of the cursor, in a view measured from its top left. It slides along a side edge
    // of `bounds` and crosses above the pointer at the bottom one, so it stays whole and never sits under the pointer.
    static func frame(of size: CGSize, at pointer: CGPoint, in bounds: CGRect) -> CGRect {
        var origin = CGPoint(x: pointer.x - size.width / 2, y: pointer.y + drop)
        if origin.y + size.height > bounds.maxY - margin { origin.y = pointer.y - drop - size.height }
        origin.x = max(bounds.minX + margin, min(origin.x, bounds.maxX - margin - size.width))
        origin.y = max(bounds.minY + margin, origin.y)
        return CGRect(origin: origin, size: size)
    }

    private static let drop = ChromeMetrics.Spacing.s16
    private static let margin = ChromeMetrics.Spacing.s4
}
