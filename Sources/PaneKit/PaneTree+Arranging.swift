internal import ZenTermCore

extension PaneTree {
    /// Reverses the members of the run on `axis` nearest above `leaf`: `.vertical` flips a row, `.horizontal` a column.
    /// Each member keeps its weight, so the result is a mirror. Nil when no run on `axis` holds `leaf`.
    public func flippingRun(on axis: SplitAxis, around leaf: PaneID, newSplit: () -> SplitID) -> PaneTree? {
        paneTreeFlippingRun(tree: flatTree, axis: axis.coreAxis, around: Int64(leaf.raw))
            .map { PaneTree.fromMinted($0, newSplit: newSplit) }
    }

    /// Gives every member of the run that holds `leaf` as a member the same weight. Nil when `leaf` is the only pane.
    public func equalizingRun(of leaf: PaneID, newSplit: () -> SplitID) -> PaneTree? {
        paneTreeEqualizingRun(tree: flatTree, leaf: Int64(leaf.raw))
            .map { PaneTree.fromMinted($0, newSplit: newSplit) }
    }

    /// Gives the members of every run in the tree the same weight within their run. Nil for a single pane.
    public func equalizingAllRuns(newSplit: () -> SplitID) -> PaneTree? {
        paneTreeEqualizingAllRuns(tree: flatTree)
            .map { PaneTree.fromMinted($0, newSplit: newSplit) }
    }
}
