import CoreGraphics

extension PaneNode {
    /// Each pane's frame when the tree fills `rect` with `gap` between neighboring panes. A split's `a` side is nearer
    /// the origin, and a pane at its floor keeps it. Nil when the panes' floors do not fit `rect`.
    public func frames(in rect: CGRect, gap: Double) -> [PaneID: CGRect]? {
        guard minimumExtent(on: .vertical, gap: gap) <= rect.width,
            minimumExtent(on: .horizontal, gap: gap) <= rect.height
        else { return nil }
        return fittedFrames(in: rect, gap: gap)
    }

    private func fittedFrames(in rect: CGRect, gap: Double) -> [PaneID: CGRect] {
        guard case .split(_, let axis, let ratio, let a, let b) = self else { return [firstLeaf: rect] }
        let isRow = axis == .vertical
        let divider = Self.divider(
            ratio, a, b, from: isRow ? rect.minX : rect.minY, to: isRow ? rect.maxX : rect.maxY, axis: axis, gap: gap)
        let first: CGRect
        let second: CGRect
        if isRow {
            first = CGRect(x: rect.minX, y: rect.minY, width: divider - gap / 2 - rect.minX, height: rect.height)
            second = CGRect(
                x: divider + gap / 2, y: rect.minY, width: rect.maxX - divider - gap / 2, height: rect.height)
        } else {
            first = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: divider - gap / 2 - rect.minY)
            second = CGRect(
                x: rect.minX, y: divider + gap / 2, width: rect.width, height: rect.maxY - divider - gap / 2)
        }
        return a.fittedFrames(in: first, gap: gap).merging(b.fittedFrames(in: second, gap: gap)) { kept, _ in kept }
    }

    static func divider(
        _ ratio: Double, _ a: PaneNode, _ b: PaneNode, from start: Double, to end: Double, axis: SplitAxis, gap: Double
    ) -> Double {
        let lowest = start + a.minimumExtent(on: axis, gap: gap) + gap / 2
        let highest = end - b.minimumExtent(on: axis, gap: gap) - gap / 2
        return min(max(start + ratio * (end - start), lowest), highest)
    }
}
