import CoreGraphics
internal import ZenTermCore

extension PaneTree {
    /// Moves `leaf` one step in `direction`. It exchanges places with a neighboring pane in its run, or joins a
    /// neighboring branch beside the pane `nearestLeaf` finds in `frames`, or leaves its run for the nearest run on that
    /// axis above it, or becomes a full member at that edge of the layout. Focus stays. Nil when it is
    /// already that edge, or when `frames` lacks the pane or every pane of the branch it would join.
    public func moving(
        _ leaf: PaneID, _ direction: Direction, frames: [PaneID: CGRect], newSplit: () -> SplitID
    ) -> PaneTree? {
        paneTreeMoving(
            tree: flatTree, leaf: Int64(leaf.raw), direction: direction.coreDirection,
            frames: PaneCoreBridge.frameEntries(frames)
        ).map { PaneTree.fromMinted($0, newSplit: newSplit) }
    }
}
