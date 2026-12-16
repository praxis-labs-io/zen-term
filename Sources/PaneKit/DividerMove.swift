import Foundation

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
        DividerMove(of: split, in: root, gap: gap, extentOf: extentOf)?.shownSplit
    }

    /// Moves the divider of `split` as near `ratio` of its drawn extent as the panes' floors allow. A pane at its floor
    /// is pushed along and takes room from the panes past it. Nil when the divider stays where it is.
    public func movingDivider(
        of split: SplitID, to ratio: Double, gap: Double, extentOf: (SplitID) -> Double?
    ) -> PaneTree? {
        guard let move = DividerMove(of: split, in: root, gap: gap, extentOf: extentOf),
            let moved = move.moving(to: ratio)
        else { return nil }
        return PaneTree(root: root.replacing(move.scopeID, with: moved), focusedLeaf: focusedLeaf)
    }
}

private struct DividerMove {
    struct Span {
        var start: Double
        var end: Double
        var extent: Double { end - start }

        func ratio(of divider: Double) -> Double { (divider - start) / extent }
    }

    private static let tolerance = 0.001

    let shownSplit: ShownSplit
    let scopeID: SplitID
    private let shown: (span: Span, divider: Double)
    private let split: SplitID
    // The outermost split on the axis around the moved divider whose panes fit, so an overfull row blocks only itself.
    private let root: PaneNode
    private let axis: SplitAxis
    private let gap: Double
    private let canvas: Span

    init?(of split: SplitID, in tree: PaneNode, gap: Double, extentOf: (SplitID) -> Double?) {
        let path = tree.path(to: split)
        guard case .split(_, let axis, _, let a, let b)? = path.last else { return nil }
        var scope: (id: SplitID, node: PaneNode, extent: Double)?
        for node in path {
            guard case .split(let id, axis, _, _, _) = node, let extent = extentOf(id), extent > 0,
                node.minimumExtent(on: axis, gap: gap) <= extent
            else { continue }
            scope = (id, node, extent)
            break
        }
        guard let scope else { return nil }
        let canvas = Span(start: 0, end: scope.extent)
        guard let shown = Self.locate(split, in: scope.node, over: canvas, axis: axis, gap: gap) else { return nil }
        self.split = split
        self.axis = axis
        self.gap = gap
        self.canvas = canvas
        self.shown = shown
        scopeID = scope.id
        root = scope.node
        shownSplit = ShownSplit(
            ratio: shown.span.ratio(of: shown.divider), extent: shown.span.extent,
            leastA: a.minimumExtent(on: axis, gap: gap), leastB: b.minimumExtent(on: axis, gap: gap))
    }

    func moving(to ratio: Double) -> PaneNode? {
        guard let room = room(in: root) else { return nil }
        let proposed = shown.span.start + ratio * shown.span.extent
        let target = min(max(proposed, canvas.start + room.before), canvas.end - room.after)
        guard abs(target - shown.divider) > Self.tolerance else { return nil }
        return placing(root, from: canvas, to: canvas, target: target)
    }

    private static func locate(
        _ split: SplitID, in node: PaneNode, over span: Span, axis: SplitAxis, gap: Double
    ) -> (span: Span, divider: Double)? {
        guard case .split(let id, let nodeAxis, let ratio, let a, let b) = node else { return nil }
        guard nodeAxis == axis else {
            return locate(split, in: a, over: span, axis: axis, gap: gap)
                ?? locate(split, in: b, over: span, axis: axis, gap: gap)
        }
        let divider = divider(ratio, a, b, over: span, axis: axis, gap: gap)
        if id == split { return (span, divider) }
        return locate(split, in: a, over: Span(start: span.start, end: divider - gap / 2), axis: axis, gap: gap)
            ?? locate(split, in: b, over: Span(start: divider + gap / 2, end: span.end), axis: axis, gap: gap)
    }

    private static func divider(
        _ ratio: Double, _ a: PaneNode, _ b: PaneNode, over span: Span, axis: SplitAxis, gap: Double
    ) -> Double {
        let lowest = span.start + a.minimumExtent(on: axis, gap: gap) + gap / 2
        let highest = span.end - b.minimumExtent(on: axis, gap: gap) - gap / 2
        return min(max(span.start + ratio * span.extent, lowest), highest)
    }

    // The least distance from the moved divider to each end of `node`, or nil when the divider is not in it.
    private func room(in node: PaneNode) -> (before: Double, after: Double)? {
        guard case .split(let id, let nodeAxis, _, let a, let b) = node else { return nil }
        let first = a.minimumExtent(on: axis, gap: gap)
        let second = b.minimumExtent(on: axis, gap: gap)
        if id == split { return (first + gap / 2, second + gap / 2) }
        if let room = room(in: a) {
            return nodeAxis == axis ? (room.before, room.after + gap + second) : room
        }
        if let room = room(in: b) {
            return nodeAxis == axis ? (first + gap + room.before, room.after) : room
        }
        return nil
    }

    // Every divider around the moved one holds its place unless the panes between them are at their floors.
    private func placing(_ node: PaneNode, from old: Span, to new: Span, target: Double) -> PaneNode {
        guard case .split(let id, let nodeAxis, let ratio, let a, let b) = node else { return node }
        if id == split { return .split(id: id, axis: nodeAxis, ratio: new.ratio(of: target), a: a, b: b) }
        let roomInA = room(in: a)
        guard let room = roomInA ?? room(in: b) else { return node }
        guard nodeAxis == axis else {
            return .split(
                id: id, axis: nodeAxis, ratio: ratio,
                a: roomInA == nil ? a : placing(a, from: old, to: new, target: target),
                b: roomInA == nil ? placing(b, from: old, to: new, target: target) : b)
        }
        let was = Self.divider(ratio, a, b, over: old, axis: axis, gap: gap)
        let divider =
            roomInA == nil ? min(was, target - room.before - gap / 2) : max(was, target + room.after + gap / 2)
        let isUnmoved =
            [divider - was, new.start - old.start, new.end - old.end].allSatisfy { abs($0) <= Self.tolerance }
        let nextRatio = isUnmoved ? ratio : new.ratio(of: divider)
        guard roomInA == nil else {
            let inner = placing(
                a, from: Span(start: old.start, end: was - gap / 2),
                to: Span(start: new.start, end: divider - gap / 2), target: target)
            return .split(id: id, axis: nodeAxis, ratio: nextRatio, a: inner, b: b)
        }
        let inner = placing(
            b, from: Span(start: was + gap / 2, end: old.end),
            to: Span(start: divider + gap / 2, end: new.end), target: target)
        return .split(id: id, axis: nodeAxis, ratio: nextRatio, a: a, b: inner)
    }
}

extension PaneNode {
    fileprivate func path(to split: SplitID) -> [PaneNode] {
        guard case .split(let id, _, _, let a, let b) = self else { return [] }
        if id == split { return [self] }
        let below = a.path(to: split) + b.path(to: split)
        return below.isEmpty ? [] : [self] + below
    }

    fileprivate func replacing(_ split: SplitID, with node: PaneNode) -> PaneNode {
        guard case .split(let id, let axis, let ratio, let a, let b) = self else { return self }
        if id == split { return node }
        return .split(
            id: id, axis: axis, ratio: ratio, a: a.replacing(split, with: node), b: b.replacing(split, with: node))
    }
}
