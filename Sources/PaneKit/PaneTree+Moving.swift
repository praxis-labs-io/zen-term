import CoreGraphics

extension PaneTree {
    /// Moves `leaf` one step in `direction`. It exchanges places with a neighboring pane in its run, or joins a
    /// neighboring branch beside the pane `nearestLeaf` finds in `frames`, or leaves its run for the nearest run on that
    /// axis above it, or becomes a full member at that edge of the layout. Focus stays. Nil when it is
    /// already that edge, or when `frames` lacks the pane or every pane of the branch it would join.
    public func moving(
        _ leaf: PaneID, _ direction: Direction, frames: [PaneID: CGRect], newSplit: () -> SplitID
    ) -> PaneTree? {
        let splits = Array(root.path(to: .leaf(leaf)).dropLast())
        guard let ownAxis = splits.last?.splitAxis else { return nil }
        let axis = direction.axis
        let ownTop = PaneNode.runTop(in: splits, of: splits.count - 1)
        var above = splits[...]
        if ownAxis == axis, let run = PaneRun(flattening: splits[ownTop]), let place = run.index(of: .leaf(leaf)) {
            let neighbor = place + (direction.isForward ? 1 : -1)
            if run.members.indices.contains(neighbor) {
                let moved = root.moving(
                    leaf, from: place, to: neighbor, in: run, under: splits[ownTop], direction, frames, newSplit)
                return moved.map { PaneTree(root: $0, focusedLeaf: focusedLeaf) }
            }
            above = splits[..<ownTop]
        }
        guard let closed = PaneNode.close(node: root, leaf: leaf)?.node else { return nil }
        let moved: PaneNode?
        if let enclosing = above.lastIndex(where: { $0.splitAxis == axis }) {
            moved = closed.inserting(
                leaf, beside: splits[enclosing + 1].ref(without: leaf), on: axis, after: direction.isForward,
                newSplit: newSplit)
        } else if ownAxis == axis, ownTop == 0 {
            moved = nil
        } else {
            moved = closed.inserting(leaf, beside: closed.ref, on: axis, after: direction.isForward, newSplit: newSplit)
        }
        return moved.map { PaneTree(root: $0, focusedLeaf: focusedLeaf) }
    }
}

extension PaneNode {
    fileprivate func moving(
        _ leaf: PaneID, from place: Int, to neighbor: Int, in run: PaneRun, under top: PaneNode,
        _ direction: Direction, _ frames: [PaneID: CGRect], _ newSplit: () -> SplitID
    ) -> PaneNode? {
        let branch = run.members[neighbor].node
        guard branch.splitAxis != nil else {
            var exchanged = run
            exchanged.exchangeNodes(place, neighbor)
            return replacing(top.ref, with: exchanged.rebuilt(newSplit: newSplit))
        }
        let inBranch = frames.filter { $0.key == leaf || branch.contains($0.key) }
        guard let nearest = nearestLeaf(from: leaf, frames: inBranch, direction: direction),
            let from = frames[leaf], let to = frames[nearest],
            let closed = PaneNode.close(node: self, leaf: leaf)?.node,
            let nearestAxis = closed.path(to: .leaf(nearest)).dropLast().last?.splitAxis
        else { return nil }
        let after: Bool
        if nearestAxis == direction.axis {
            after = !direction.isForward
        } else {
            after = nearestAxis == .vertical ? from.midX > to.midX : from.midY > to.midY
        }
        return closed.inserting(leaf, beside: .leaf(nearest), on: nearestAxis, after: after, newSplit: newSplit)
    }
}
