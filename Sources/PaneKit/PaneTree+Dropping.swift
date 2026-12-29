import CoreGraphics
internal import ZenTermCore

/// What dropping a pane on a slot does to it.
public enum PaneDrop: Equatable, Sendable {
    /// The frame the pane takes.
    case lands(CGRect)
    /// The layout has no room for the pane at `PaneFloor`, or is already short of it.
    case refused
}

extension PaneTree {
    /// The slot under `point` for a pane dragged over the layout that fills `bounds`, where `frames` holds each drawn
    /// pane. Within `reach` of an edge of `bounds` it is that root edge, within `reach` of a divider that divider, and
    /// otherwise the pane under the point: its middle third each way swaps with a `dragged` pane that has a place to
    /// trade, and the rest is its nearest edge. A pane of this tree has one, and so does a pane outside it when
    /// `holdsPlace`, as a drawer's pane does. Nil outside `bounds` and over `dragged`.
    public func slot(
        at point: CGPoint, dragging dragged: PaneID?, holdsPlace: Bool = false, frames: [PaneID: CGRect],
        in bounds: CGRect, reach: Double
    ) -> PaneSlot? {
        paneTreeSlot(
            tree: flatTree, point: point.corePoint, dragged: dragged.map { Int64($0.raw) }, holdsPlace: holdsPlace,
            frames: PaneCoreBridge.frameEntries(frames), bounds: bounds.coreRect, reach: reach
        )?.paneSlot
    }

    /// The share of a pane's width and of its height that swaps, about its middle.
    public static let centerShare = paneCenterShare()

    /// The gap the divider of `split` runs along, as long as the two members it separates. Nil for a split that is
    /// not drawn.
    public func dividerBand(of split: SplitID, frames: [PaneID: CGRect]) -> (axis: SplitAxis, band: CGRect)? {
        paneTreeDividerBand(tree: flatTree, split: Int64(split.raw), frames: PaneCoreBridge.frameEntries(frames))
            .map { ($0.axis.paneAxis, $0.band.cgRect) }
    }

    /// What dropping `leaf` at `slot` does when the layout fills `rect` with `gap` between panes. A leaf outside the
    /// tree arrives. Nil when `placing` gives nothing, or when the layout would keep its shape and change only weights.
    public func drop(_ leaf: PaneID, at slot: PaneSlot, in rect: CGRect, gap: Double) -> PaneDrop? {
        paneTreeDrop(tree: flatTree, leaf: Int64(leaf.raw), slot: slot.coreSlot, rect: rect.coreRect, gap: gap)?
            .paneDrop
    }
}
