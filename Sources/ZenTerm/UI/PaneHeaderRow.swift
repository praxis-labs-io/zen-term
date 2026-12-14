import AppKit

// How a pane header's row spends its width: whether every control but close drops out, and whether a web pane's title shows.
// Hidden controls still take their room on an unfocused header, so a row that keeps them all can starve the address.
struct PaneHeaderRow: Equatable {
    var collapsesControls: Bool
    var showsTitle: Bool

    struct Widths {
        var row: CGFloat
        var chip: CGFloat
        var title: CGFloat?
        var address: CGFloat?
        var controls: CGFloat
        var collapsedControls: CGFloat
    }

    static func fitting(_ widths: Widths) -> PaneHeaderRow {
        let gap = ChromeMetrics.Spacing.s8
        let lead = widths.chip + gap
        guard let address = widths.address else {
            let nameFloor = min(widths.title ?? 0, widths.controls)
            return PaneHeaderRow(
                collapsesControls: collapses(widths.row, needing: lead + nameFloor + gap + widths.controls),
                showsTitle: true)
        }
        let titleFloor = widths.title.map { Self.titleFloor($0) }
        let claim = min(address, widths.controls)
        let collapsed = collapses(
            widths.row, needing: lead + (titleFloor.map { $0 + gap } ?? 0) + claim + gap + widths.controls)
        let controls = collapsed ? widths.collapsedControls : widths.controls
        let titleRoom = widths.row - lead - gap - claim - gap - controls
        let showsTitle = titleFloor.map { widths.row == 0 || titleRoom >= $0 } ?? false
        return PaneHeaderRow(collapsesControls: collapsed, showsTitle: showsTitle)
    }

    // A shown title keeps this much ahead of the address, which then truncates down to the controls' width.
    static func titleFloor(_ title: CGFloat) -> CGFloat { min(title, ChromeMetrics.ControlWidth.paneTitleMin) }

    private static func collapses(_ row: CGFloat, needing needed: CGFloat) -> Bool { row > 0 && row < needed }
}
