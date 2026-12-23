extension PaneTree {
    /// Puts `leaf` at `slot`. A leaf already in the tree leaves its place first, as `closing` removes it. A member
    /// joining a run of n takes 1/(n+1) of it and the others keep their proportions. Focus stays. Nil when the slot is
    /// not in the tree, names `leaf` itself, or `leaf` is the only pane.
    public func placing(_ leaf: PaneID, at slot: PaneSlot, newSplit: () -> SplitID) -> PaneTree? {
        if case .swap(let other) = slot { return swapping(leaf, with: other) }
        var base = root
        if root.contains(leaf) {
            guard let closed = PaneNode.close(node: root, leaf: leaf) else { return nil }
            base = closed.node
        }
        let placed: PaneNode?
        switch slot {
        case .edge(let pane, let side):
            placed = PaneNode.splitting(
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
        case .swap:
            placed = nil
        }
        return placed.map { PaneTree(root: $0, focusedLeaf: focusedLeaf) }
    }

    /// The split whose divider separates `a` from `b`, when they sit in neighboring members of one row or column.
    /// A `leaf` about to be placed there is left out first, so it may already sit between them.
    public func divider(between a: PaneID, and b: PaneID, placing leaf: PaneID? = nil) -> SplitID? {
        var root = root
        if let leaf, leaf != a, leaf != b, let closed = PaneNode.close(node: root, leaf: leaf) { root = closed.node }
        let common = zip(root.path(to: .leaf(a)), root.path(to: .leaf(b))).prefix { $0.ref == $1.ref }.map(\.0)
        guard let parting = common.last, case .split(let id, let axis, _, _, _) = parting,
            let top = common.reversed().prefix(while: { $0.splitAxis == axis }).last,
            let run = PaneRun(flattening: top),
            let first = run.members.firstIndex(where: { $0.node.contains(a) }),
            let second = run.members.firstIndex(where: { $0.node.contains(b) }), abs(first - second) == 1
        else { return nil }
        return id
    }

    /// The two panes trade places and every split and ratio stays. Focus stays. Nil when either is not in the tree,
    /// or they are one pane.
    public func swapping(_ leaf: PaneID, with other: PaneID) -> PaneTree? {
        guard leaf != other, root.contains(leaf), root.contains(other) else { return nil }
        return PaneTree(root: root.exchanging(leaf, other), focusedLeaf: focusedLeaf)
    }
}

extension PaneNode {
    fileprivate func exchanging(_ first: PaneID, _ second: PaneID) -> PaneNode {
        switch self {
        case .leaf(first): return .leaf(second)
        case .leaf(second): return .leaf(first)
        case .leaf: return self
        case .split(let id, let axis, let ratio, let a, let b):
            return .split(
                id: id, axis: axis, ratio: ratio, a: a.exchanging(first, second), b: b.exchanging(first, second))
        }
    }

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
