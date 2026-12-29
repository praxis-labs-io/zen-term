import Foundation
internal import ZenTermCore

/// A split as drawn: the ratio and extent it has once every pane's floor is met, and the least extent of each side.
public struct ShownSplit: Equatable {
    public let ratio: Double
    public let extent: Double
    public let leastA: Double
    public let leastB: Double
}

extension PaneTree {
    /// `split` as drawn, where `extentOf` gives a split's drawn extent on its own axis. Nil when `split` is not in the
    /// tree or its panes' floors do not fit.
    public func shownSplit(_ split: SplitID, gap: Double, extentOf: (SplitID) -> Double?) -> ShownSplit? {
        paneTreeShownSplit(
            tree: flatTree, split: Int64(split.raw), gap: gap, extents: root.collectSplitExtents(extentOf)
        )?.paneShownSplit
    }

    /// Moves the divider of `split` as near `ratio` of its drawn extent as the panes' floors allow. A pane at its floor
    /// is pushed along and takes room from the panes past it. Nil when the divider stays where it is.
    public func movingDivider(
        of split: SplitID, to ratio: Double, gap: Double, extentOf: (SplitID) -> Double?
    ) -> PaneTree? {
        paneTreeMovingDivider(
            tree: flatTree, split: Int64(split.raw), ratio: ratio, gap: gap, extents: root.collectSplitExtents(extentOf)
        ).map { PaneTree.fromFlat($0) }
    }
}
