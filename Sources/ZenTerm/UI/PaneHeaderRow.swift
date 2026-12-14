import AppKit

// How a pane header's row spends its width: whether every control but close drops out, and how wide a web pane's title shows.
struct PaneHeaderRow: Equatable {
    var collapsesControls: Bool
    var showsTitle: Bool
    // A web title's width: its floor, then the address as the field shows it, then the title up to its cap, then the field.
    var titleWidth: CGFloat?

    struct Widths {
        var row: CGFloat
        var chip: CGFloat
        var title: CGFloat?
        var address: CGFloat?
        var controls: CGFloat
        var collapsedControls: CGFloat
    }

    // `shownAddress` answers the width the field needs to show its address within a field that wide, since a long
    // path shortens to fit.
    static func fitting(_ widths: Widths, shownAddress: (CGFloat) -> CGFloat = { _ in .infinity }) -> PaneHeaderRow {
        let gap = ChromeMetrics.Spacing.s8
        let lead = widths.chip + gap
        guard let address = widths.address else {
            let nameFloor = min(widths.title ?? 0, widths.controls)
            return PaneHeaderRow(
                collapsesControls: collapses(widths.row, needing: lead + nameFloor + gap + widths.controls),
                showsTitle: true)
        }
        guard let title = widths.title else {
            return PaneHeaderRow(
                collapsesControls: collapses(
                    widths.row, needing: lead + min(address, widths.controls) + gap + widths.controls),
                showsTitle: false)
        }
        let floor = titleFloor(title)
        let claim = min(address, widths.controls)
        let collapsed = collapses(widths.row, needing: lead + floor + gap + claim + gap + widths.controls)
        let controls = collapsed ? widths.collapsedControls : widths.controls
        let room = widths.row - lead - gap - controls
        guard widths.row > 0 else {
            return PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: floor)
        }
        guard room - gap - claim >= floor else { return PaneHeaderRow(collapsesControls: collapsed, showsTitle: false) }
        let cap = min(title, ChromeMetrics.ControlWidth.paneTitleMax)
        let shown = min(address, shownAddress(room - gap - floor))
        let width = min(cap, max(floor, room - gap - shown))
        return PaneHeaderRow(collapsesControls: collapsed, showsTitle: true, titleWidth: width)
    }

    // A shown title keeps this much ahead of the address, which then truncates down to the controls' width.
    private static func titleFloor(_ title: CGFloat) -> CGFloat { min(title, ChromeMetrics.ControlWidth.paneTitleMin) }

    private static func collapses(_ row: CGFloat, needing needed: CGFloat) -> Bool { row > 0 && row < needed }
}
