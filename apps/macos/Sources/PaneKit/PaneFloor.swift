import Foundation
internal import ZenTermCore

/// The smallest a pane in a tab's tree may be, in points, and the room and ratios that keep every pane at it.
public enum PaneFloor {
    public static let width: Double = paneFloorWidth()
    public static let height: Double = paneFloorHeight()

    /// The floor along `axis`: the width for `.vertical`, the height for `.horizontal`.
    public static func extent(on axis: SplitAxis) -> Double {
        paneFloorExtent(axis: axis.coreAxis)
    }

    /// Whether a pane `width` by `height` holds two panes at the floor, split on `axis` with `gap` between them.
    public static func hasRoomToSplit(width: Double, height: Double, on axis: SplitAxis, gap: Double) -> Bool {
        paneFloorHasRoomToSplit(width: width, height: height, axis: axis.coreAxis, gap: gap)
    }

    /// The axis that splits a pane's longer side, or the other one when only that has room. A square pane splits on
    /// `.vertical`.
    public static func bestFitAxis(width: Double, height: Double, gap: Double) -> SplitAxis {
        paneFloorBestFitAxis(width: width, height: height, gap: gap).paneAxis
    }
}

extension PaneNode {
    /// The least extent on `axis` that keeps every pane at its floor, with `gap` between neighboring panes.
    public func minimumExtent(on axis: SplitAxis, gap: Double) -> Double {
        paneNodeMinimumExtent(nodes: flatNodes, axis: axis.coreAxis, gap: gap)
    }

    /// Whether every pane keeps its floor when this layout replaces `current` in `size`. On an axis where `current` is
    /// already short of room, it only has to need no more than `current` does.
    public func keepsFloors(in size: CGSize, gap: Double, replacing current: PaneNode) -> Bool {
        paneNodeKeepsFloors(nodes: flatNodes, size: size.coreSize, gap: gap, replacing: current.flatNodes)
    }
}
