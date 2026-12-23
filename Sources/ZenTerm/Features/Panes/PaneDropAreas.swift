import CoreGraphics
import PaneKit

// Where each drop of a dragged pane is drawn in a tab. Every rect is measured from the top left of the tab's content.
struct PaneDropAreas {
    // The tiled layout as drawn, and each of its panes.
    let layout: CGRect
    let frames: [PaneID: CGRect]
    let tree: PaneTree

    // Nil for a slot the layout does not draw.
    func mark(of slot: PaneSlot, _ drop: PaneDrop, swapLabel: (PaneID) -> String) -> PaneDropMark? {
        guard let shape = shape(of: slot) else { return nil }
        if drop == .refused { return PaneDropMark(shape: shape, label: PaneDropMark.noRoom, tone: .refused) }
        guard case .swap(let pane) = slot else { return PaneDropMark(shape: shape) }
        return PaneDropMark(shape: shape, label: swapLabel(pane))
    }

    // An edge of a pane is the half of it the dragged pane takes, and a swap is the whole pane. A divider is a line
    // in the gap it runs along, and an edge of the layout a line along that edge, inside it.
    func shape(of slot: PaneSlot) -> PaneDropMark.Shape? {
        switch slot {
        case .edge(let pane, let side): frames[pane].map { .area(Self.half(of: $0, on: side)) }
        case .swap(let pane): frames[pane].map(PaneDropMark.Shape.area)
        case .divider(let split):
            tree.dividerBand(of: split, frames: frames).map { divider in
                .line(Self.line(along: divider.band, isUpright: divider.axis == .vertical))
            }
        case .rootEdge(let side): .line(Self.strip(of: layout, on: side))
        case .rootEnd: nil
        }
    }

    static func bar(_ edge: DrawerEdge, in tab: CGRect, label: String) -> PaneDropMark {
        let bar = strip(of: tab, on: edge == .bottom ? .down : .right, thickness: barThickness)
        return PaneDropMark(shape: .bar(bar, edge), label: label)
    }

    static let barThickness = ChromeMetrics.Spacing.s20

    private static func half(of frame: CGRect, on side: Direction) -> CGRect {
        let isSideways = side == .left || side == .right
        return strip(of: frame, on: side, thickness: (isSideways ? frame.width : frame.height) / 2)
    }

    private static func strip(
        of frame: CGRect, on side: Direction, thickness: CGFloat = InsertionLine.thickness
    ) -> CGRect {
        switch side {
        case .left: CGRect(x: frame.minX, y: frame.minY, width: thickness, height: frame.height)
        case .right: CGRect(x: frame.maxX - thickness, y: frame.minY, width: thickness, height: frame.height)
        case .up: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
        case .down: CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
        }
    }

    private static func line(along band: CGRect, isUpright: Bool) -> CGRect {
        let thickness = InsertionLine.thickness
        return isUpright
            ? CGRect(x: band.midX - thickness / 2, y: band.minY, width: thickness, height: band.height)
            : CGRect(x: band.minX, y: band.midY - thickness / 2, width: band.width, height: thickness)
    }
}
