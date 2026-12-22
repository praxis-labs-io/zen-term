extension PaneNode {
    enum Ref: Equatable {
        case leaf(PaneID)
        case split(SplitID)
    }

    var ref: Ref {
        switch self {
        case .leaf(let id): return .leaf(id)
        case .split(let id, _, _, _, _): return .split(id)
        }
    }

    var splitAxis: SplitAxis? {
        guard case .split(_, let axis, _, _, _) = self else { return nil }
        return axis
    }

    func path(to ref: Ref) -> [PaneNode] {
        if self.ref == ref { return [self] }
        guard case .split(_, _, _, let a, let b) = self else { return [] }
        let inA = a.path(to: ref)
        let below = inA.isEmpty ? b.path(to: ref) : inA
        return below.isEmpty ? [] : [self] + below
    }

    func replacing(_ ref: Ref, with node: PaneNode) -> PaneNode {
        if self.ref == ref { return node }
        guard case .split(let id, let axis, let ratio, let a, let b) = self else { return self }
        return .split(
            id: id, axis: axis, ratio: ratio, a: a.replacing(ref, with: node), b: b.replacing(ref, with: node))
    }

    func ref(without leaf: PaneID) -> Ref {
        guard case .split(_, _, _, let a, let b) = self else { return ref }
        if a.ref == .leaf(leaf) { return b.ref }
        if b.ref == .leaf(leaf) { return a.ref }
        return ref
    }

    func edgeMember(on axis: SplitAxis, last: Bool) -> PaneNode {
        guard case .split(_, axis, _, let a, let b) = self else { return self }
        return (last ? b : a).edgeMember(on: axis, last: last)
    }

    static func runTop(in splits: [PaneNode], of index: Int) -> Int {
        var top = index
        while top > 0, splits[top - 1].splitAxis == splits[index].splitAxis { top -= 1 }
        return top
    }
}
