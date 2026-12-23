import CoreGraphics

/// What dropping a pane on a slot does to it.
public enum PaneDrop: Equatable, Sendable {
    /// The frame the pane takes.
    case lands(CGRect)
    /// The layout has no room for the pane at `PaneFloor`, or is already short of it.
    case refused
}

extension PaneTree {
    /// The slot under `point` for a pane dragged over the layout that fills `bounds`, where `frames` holds each drawn
    /// pane. Within `reach` of an edge of `bounds` it is that root edge, within `reach` of a divider that divider, and
    /// otherwise the pane under the point: its middle third each way swaps with a `dragged` pane that has a place to
    /// trade, and the rest is its nearest edge. A pane of this tree has one, and so does a pane outside it when
    /// `holdsPlace`, as a drawer's pane does. Nil outside `bounds` and over `dragged`.
    public func slot(
        at point: CGPoint, dragging dragged: PaneID?, holdsPlace: Bool = false, frames: [PaneID: CGRect],
        in bounds: CGRect, reach: Double
    ) -> PaneSlot? {
        guard bounds.contains(point) else { return nil }
        let edges: [(Direction, Double)] = [
            (.left, point.x - bounds.minX), (.right, bounds.maxX - point.x),
            (.up, point.y - bounds.minY), (.down, bounds.maxY - point.y),
        ]
        if let (side, distance) = edges.min(by: { $0.1 < $1.1 }), distance < reach { return .rootEdge(side) }
        let dividers = root.dividers(frames: frames).compactMap { divider in
            divider.distance(to: point).map { (divider.split, $0) }
        }
        if let (split, distance) = dividers.min(by: { $0.1 < $1.1 }), distance < reach { return .divider(split) }
        guard let (pane, frame) = frames.first(where: { $0.value.contains(point) }), pane != dragged,
            frame.width > 0, frame.height > 0
        else { return nil }
        let across = (point.x - frame.midX) / frame.width
        let down = (point.y - frame.midY) / frame.height
        let reachesCenter = abs(across) < Self.centerShare / 2 && abs(down) < Self.centerShare / 2
        if reachesCenter, holdsPlace || dragged.map(root.contains) == true { return .swap(with: pane) }
        if abs(across) > abs(down) { return .edge(of: pane, across < 0 ? .left : .right) }
        return .edge(of: pane, down < 0 ? .up : .down)
    }

    /// The share of a pane's width and of its height that swaps, about its middle.
    public static let centerShare = 1.0 / 3

    /// The gap the divider of `split` runs along, as long as the two members it separates. Nil for a split that is
    /// not drawn.
    public func dividerBand(of split: SplitID, frames: [PaneID: CGRect]) -> (axis: SplitAxis, band: CGRect)? {
        root.dividers(frames: frames).first { $0.split == split }.map { ($0.axis, $0.band) }
    }

    /// What dropping `leaf` at `slot` does when the layout fills `rect` with `gap` between panes. A leaf outside the
    /// tree arrives. Nil when `placing` gives nothing, or when the layout would keep its shape and change only weights.
    public func drop(_ leaf: PaneID, at slot: PaneSlot, in rect: CGRect, gap: Double) -> PaneDrop? {
        var minted = 0
        let mint = {
            minted -= 1
            return SplitID(minted)
        }
        guard let placed = placing(leaf, at: slot, newSplit: mint), placed.root.shape != root.shape else { return nil }
        guard placed.root.keepsFloors(in: rect.size, gap: gap, replacing: root),
            let frames = placed.root.frames(in: rect, gap: gap), let frame = frames[leaf]
        else { return .refused }
        return .lands(frame)
    }
}

private struct PaneDivider {
    let split: SplitID
    let axis: SplitAxis
    let band: CGRect

    // Along the split's axis, from the middle of the band. Nil beside the divider's ends.
    func distance(to point: CGPoint) -> Double? {
        if axis == .vertical {
            guard point.y >= band.minY, point.y <= band.maxY else { return nil }
            return max(abs(point.x - band.midX) - band.width / 2, 0)
        }
        guard point.x >= band.minX, point.x <= band.maxX else { return nil }
        return max(abs(point.y - band.midY) - band.height / 2, 0)
    }
}

extension PaneNode {
    fileprivate func extent(frames: [PaneID: CGRect]) -> CGRect? {
        leafIDs.compactMap { frames[$0] }.reduce(nil) { $0?.union($1) ?? $1 }
    }

    fileprivate func dividers(frames: [PaneID: CGRect]) -> [PaneDivider] {
        guard case .split(let id, let axis, _, let a, let b) = self else { return [] }
        let below = a.dividers(frames: frames) + b.dividers(frames: frames)
        guard let first = a.extent(frames: frames), let second = b.extent(frames: frames) else { return below }
        let whole = first.union(second)
        let band =
            axis == .vertical
            ? CGRect(x: first.maxX, y: whole.minY, width: second.minX - first.maxX, height: whole.height)
            : CGRect(x: whole.minX, y: first.maxY, width: whole.width, height: second.minY - first.maxY)
        return [PaneDivider(split: id, axis: axis, band: band)] + below
    }
}

// A layout with its runs read flat, so two trees that nest one run differently or weigh it differently are equal.
private indirect enum PaneShape: Equatable {
    case pane(PaneID)
    case run(SplitAxis, [PaneShape])
}

extension PaneNode {
    fileprivate var shape: PaneShape {
        guard let run = PaneRun(flattening: self) else { return .pane(firstLeaf) }
        return .run(run.axis, run.members.map(\.node.shape))
    }
}
