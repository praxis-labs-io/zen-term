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

    /// The axis that splits a pane's longer side, or the other one when only that has room. A square pane splits on
    /// `.vertical`.
    public static func bestFitAxis(width: Double, height: Double, gap: Double) -> SplitAxis {
        let (longer, shorter): (SplitAxis, SplitAxis) =
            width >= height ? (.vertical, .horizontal) : (.horizontal, .vertical)
        let onlyShorterFits =
            !hasRoomToSplit(width: width, height: height, on: longer, gap: gap)
            && hasRoomToSplit(width: width, height: height, on: shorter, gap: gap)
        return onlyShorterFits ? shorter : longer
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

    /// Whether every pane keeps its floor when this layout replaces `current` in `size`. On an axis where `current` is
    /// already short of room, it only has to need no more than `current` does.
    public func keepsFloors(in size: CGSize, gap: Double, replacing current: PaneNode) -> Bool {
        [(SplitAxis.vertical, size.width), (.horizontal, size.height)].allSatisfy { axis, extent in
            let needed = minimumExtent(on: axis, gap: gap)
            return needed <= extent || needed <= current.minimumExtent(on: axis, gap: gap)
        }
    }
}
