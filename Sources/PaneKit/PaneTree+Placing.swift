extension PaneTree {
    /// Puts `leaf` at `slot`. A leaf already in the tree leaves its place first, as `closing` removes it. A member
    /// joining a run of n takes 1/(n+1) of it and the others keep their proportions. Focus stays. Nil when the slot is
    /// not in the tree, names `leaf` itself, or `leaf` is the only pane.
    public func placing(_ leaf: PaneID, at slot: PaneSlot, newSplit: () -> SplitID) -> PaneTree? {
        var base = root
        if root.contains(leaf) {
            guard let closed = PaneNode.close(node: root, leaf: leaf) else { return nil }
            base = closed.node
        }
        let placed: PaneNode?
        switch slot {
        case .edge(let pane, let side):
            placed =
                pane == leaf
                ? nil
                : PaneNode.splitting(
                    node: base, at: pane, axis: side.axis, newLeaf: leaf, newSplit: newSplit(),
                    newLeafFirst: !side.isForward)
        case .divider(let split):
            guard case .split(_, let axis, _, let a, let b)? = root.path(to: .split(split)).last else { return nil }
            let (member, after) = b.ref == .leaf(leaf) ? (a, true) : (b, false)
            placed = base.inserting(
                leaf, beside: member.ref(without: leaf), on: axis, after: after, newSplit: newSplit)
        case .rootEdge(let side):
            placed = base.inserting(leaf, beside: base.ref, on: side.axis, after: side.isForward, newSplit: newSplit)
        case .rootEnd:
            placed = base.inserting(
                leaf, beside: base.ref, on: base.splitAxis ?? .vertical, after: true, newSplit: newSplit)
        }
        return placed.map { PaneTree(root: $0, focusedLeaf: focusedLeaf) }
    }
}

extension PaneNode {
    func inserting(
        _ leaf: PaneID, beside ref: Ref, on axis: SplitAxis, after: Bool, newSplit: () -> SplitID
    ) -> PaneNode? {
        let path = path(to: ref)
        guard let target = path.last else { return nil }
        let runAbove = path.dropLast().reversed().prefix { $0.splitAxis == axis }
        guard let top = runAbove.last ?? (target.splitAxis == axis ? target : nil),
            var run = PaneRun(flattening: top),
            let beside = run.index(of: target.edgeMember(on: axis, last: after).ref)
        else {
            let (a, b): (PaneNode, PaneNode) = after ? (target, .leaf(leaf)) : (.leaf(leaf), target)
            return replacing(ref, with: .split(id: newSplit(), axis: axis, ratio: 0.5, a: a, b: b))
        }
        run.insert(.leaf(leaf), at: after ? beside + 1 : beside)
        return replacing(top.ref, with: run.rebuilt(newSplit: newSplit))
    }
}
