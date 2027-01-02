internal import ZenTermCore

extension PaneTree {
    /// Puts `leaf` at `slot`. A leaf already in the tree leaves its place first, as `closing` removes it. A member
    /// joining a run of n takes 1/(n+1) of it and the others keep their proportions. Focus stays. Nil when the slot is
    /// not in the tree, names `leaf` itself, or `leaf` is the only pane.
    public func placing(_ leaf: PaneID, at slot: PaneSlot, newSplit: () -> SplitID) -> PaneTree? {
        paneTreePlacing(tree: flatTree, leaf: Int64(leaf.raw), slot: slot.coreSlot)
            .map { PaneTree.fromMinted($0, newSplit: newSplit) }
    }

    /// The split whose divider separates `a` from `b`, when they sit in neighboring members of one row or column.
    /// A `leaf` about to be placed there is left out first, so it may already sit between them.
    public func divider(between a: PaneID, and b: PaneID, placing leaf: PaneID? = nil) -> SplitID? {
        paneTreeDividerBetween(
            tree: flatTree, a: Int64(a.raw), b: Int64(b.raw), placing: leaf.map { Int64($0.raw) }
        ).map { SplitID(Int($0)) }
    }

    /// The two panes trade places and every split and ratio stays. Focus stays. Nil when either is not in the tree,
    /// or they are one pane.
    public func swapping(_ leaf: PaneID, with other: PaneID) -> PaneTree? {
        paneTreeSwapping(tree: flatTree, leaf: Int64(leaf.raw), other: Int64(other.raw))
            .map { PaneTree.fromFlat($0) }
    }
}
