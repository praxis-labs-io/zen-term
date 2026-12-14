import Foundation

/// The smallest a pane in a tab's tree may be, in points, and the room and ratios that keep every pane at it.
public enum PaneFloor {
    public static let width: Double = 320
    public static let height: Double = 240

    /// The floor along `axis`: the width for `.vertical`, the height for `.horizontal`.
    public static func extent(on axis: SplitAxis) -> Double {
        axis == .vertical ? width : height
    }

    /// Whether a pane `width` by `height` holds two panes at the floor, split on `axis` with `gap` between them.
    public static func hasRoomToSplit(width: Double, height: Double, on axis: SplitAxis, gap: Double) -> Bool {
        let (along, across) = axis == .vertical ? (width, height) : (height, width)
        let acrossAxis: SplitAxis = axis == .vertical ? .horizontal : .vertical
        return along >= 2 * extent(on: axis) + gap && across >= extent(on: acrossAxis)
    }
}

extension PaneTree {
    /// The ratio nearest `proposed` for `split` that keeps every pane on both its sides at the floor, when the split
    /// is `extent` long with `gap` between its sides. Nil when `split` is not in the tree or both sides cannot fit.
    public func ratio(_ proposed: Double, keepingFloorsOf split: SplitID, extent: Double, gap: Double) -> Double? {
        guard extent > 0, case .split(_, let axis, _, let a, let b)? = root.node(of: split) else { return nil }
        let lower = (a.minimumExtent(on: axis, gap: gap) + gap / 2) / extent
        let upper = 1 - (b.minimumExtent(on: axis, gap: gap) + gap / 2) / extent
        guard lower <= upper else { return nil }
        return min(max(proposed, lower), upper)
    }
}

extension PaneNode {
    /// The least extent on `axis` that keeps every pane at its floor, with `gap` between neighboring panes.
    public func minimumExtent(on axis: SplitAxis, gap: Double) -> Double {
        switch self {
        case .leaf:
            return PaneFloor.extent(on: axis)
        case .split(_, let splitAxis, _, let a, let b):
            let first = a.minimumExtent(on: axis, gap: gap)
            let second = b.minimumExtent(on: axis, gap: gap)
            return splitAxis == axis ? first + gap + second : max(first, second)
        }
    }

    fileprivate func node(of split: SplitID) -> PaneNode? {
        guard case .split(let id, _, _, let a, let b) = self else { return nil }
        return id == split ? self : a.node(of: split) ?? b.node(of: split)
    }
}
