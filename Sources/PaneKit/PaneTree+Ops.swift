import Foundation
internal import ZenTermCore

extension PaneTree {
    /// Splits `leaf` in two and focuses `newLeaf`, which goes after `leaf` (right or below) unless `newLeafFirst`.
    public func splitting(
        _ leaf: PaneID, axis: SplitAxis, newLeaf: PaneID, newSplit: SplitID, newLeafFirst: Bool = false
    ) -> PaneTree {
        PaneTree.fromFlat(
            paneTreeSplitting(
                tree: flatTree, leaf: Int64(leaf.raw), axis: axis.coreAxis, newLeaf: Int64(newLeaf.raw),
                newSplit: Int64(newSplit.raw), newLeafFirst: newLeafFirst))
    }

    /// Returns nil when `leaf` is the only leaf. Focus moves to the promoted sibling when it closes the focused leaf.
    public func closing(_ leaf: PaneID) -> PaneTree? {
        paneTreeClosing(tree: flatTree, leaf: Int64(leaf.raw)).map { PaneTree.fromFlat($0) }
    }

    /// The divider a resize of `leaf` moves: the grow side first (`positive` is right or down), else the
    /// opposite side. Nil when `leaf` has no ancestor split on `axis`.
    public func edgeSplitID(for leaf: PaneID, axis: SplitAxis, positive: Bool) -> SplitID? {
        paneTreeEdgeSplitId(tree: flatTree, leaf: Int64(leaf.raw), axis: axis.coreAxis, positive: positive)
            .map { SplitID(Int($0)) }
    }

    /// The split on `axis` nearest above `leaf`, and whether `leaf` is on its `a` side. Nil when it has none.
    public func enclosingSplit(of leaf: PaneID, axis: SplitAxis) -> (split: SplitID, onSideA: Bool)? {
        paneTreeEnclosingSplit(tree: flatTree, leaf: Int64(leaf.raw), axis: axis.coreAxis)
            .map { (SplitID(Int($0.split)), $0.onSideA) }
    }

    public func ratio(of split: SplitID) -> Double? {
        root.ratio(of: split)
    }
}

extension PaneNode {
    fileprivate func ratio(of id: SplitID) -> Double? {
        switch self {
        case .leaf:
            return nil
        case .split(let splitID, _, let ratio, let a, let b):
            if splitID == id { return ratio }
            return a.ratio(of: id) ?? b.ratio(of: id)
        }
    }
}
