extension PaneTree {
    /// Reverses the members of the run on `axis` nearest above `leaf`: `.vertical` flips a row, `.horizontal` a column.
    /// Each member keeps its weight, so the result is a mirror. Nil when no run on `axis` holds `leaf`.
    public func flippingRun(on axis: SplitAxis, around leaf: PaneID, newSplit: () -> SplitID) -> PaneTree? {
        changingRun(around: leaf, on: axis, newSplit: newSplit) { $0.reverse() }
    }

    /// Turns the run that holds `leaf` as a member onto the other axis. Its members keep their order and weights. Nil
    /// when `leaf` is the only pane.
    public func rotatingRun(of leaf: PaneID, newSplit: () -> SplitID) -> PaneTree? {
        changingRun(around: leaf, on: nil, newSplit: newSplit) {
            $0.axis = $0.axis == .vertical ? .horizontal : .vertical
        }
    }

    /// Gives every member of the run that holds `leaf` as a member the same weight. Nil when `leaf` is the only pane.
    public func equalizingRun(of leaf: PaneID, newSplit: () -> SplitID) -> PaneTree? {
        changingRun(around: leaf, on: nil, newSplit: newSplit) { $0.equalize() }
    }

    /// Gives the members of every run in the tree the same weight within their run. Nil for a single pane.
    public func equalizingAllRuns(newSplit: () -> SplitID) -> PaneTree? {
        guard root.splitAxis != nil else { return nil }
        return PaneTree(root: root.equalizingRuns(newSplit: newSplit), focusedLeaf: focusedLeaf)
    }

    private func changingRun(
        around leaf: PaneID, on axis: SplitAxis?, newSplit: () -> SplitID, _ change: (inout PaneRun) -> Void
    ) -> PaneTree? {
        let splits = Array(root.path(to: .leaf(leaf)).dropLast())
        guard let runAxis = axis ?? splits.last?.splitAxis,
            let nearest = splits.lastIndex(where: { $0.splitAxis == runAxis })
        else { return nil }
        let top = splits[PaneNode.runTop(in: splits, of: nearest)]
        guard var run = PaneRun(flattening: top) else { return nil }
        change(&run)
        return PaneTree(root: root.replacing(top.ref, with: run.rebuilt(newSplit: newSplit)), focusedLeaf: focusedLeaf)
    }
}

extension PaneNode {
    fileprivate func equalizingRuns(newSplit: () -> SplitID) -> PaneNode {
        guard var run = PaneRun(flattening: self) else { return self }
        run.mapNodes { $0.equalizingRuns(newSplit: newSplit) }
        run.equalize()
        return run.rebuilt(newSplit: newSplit)
    }
}
