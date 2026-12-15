import AppKit

// How a pane header's row spends its width: whether every control but close drops out, and how wide a web pane's title shows.
struct PaneHeaderRow: Equatable {
    var collapsesControls: Bool
    var showsTitle: Bool
    var titleWidth: CGFloat?

    struct Widths {
        var row: CGFloat
        var chip: CGFloat
        var title: CGFloat?
        var address: CGFloat?
        var controls: CGFloat
        var collapsedControls: CGFloat
        // A file's narrowest form claims room ahead of the title growing past its floor.
        var addressAhead: CGFloat?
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
        let claim = ChromeMetrics.ControlWidth.paneAddressMin
        let collapsed = collapses(widths.row, needing: lead + claim + gap + widths.controls)
        guard let title = widths.title else {
            return PaneHeaderRow(collapsesControls: collapsed, showsTitle: false)
        }
        let floor = titleFloor(title)
        guard widths.row > 0 else {
            return PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: floor)
        }
        guard !collapsed else {
            return PaneHeaderRow(collapsesControls: true, showsTitle: false)
        }
        let room = widths.row - lead - gap - widths.controls
        guard room - gap - claim >= floor else {
            return PaneHeaderRow(collapsesControls: false, showsTitle: false)
        }
        let cap = min(title, ChromeMetrics.ControlWidth.paneTitleMax)
        let ahead = max(widths.addressAhead ?? address, claim)
        let width = min(cap, max(floor, room - gap - ahead))
        return PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: width)
    }

    private static func titleFloor(_ title: CGFloat) -> CGFloat { min(title, ChromeMetrics.ControlWidth.paneTitleMin) }

    private static func collapses(_ row: CGFloat, needing needed: CGFloat) -> Bool { row > 0 && row < needed }
}
