import CoreGraphics
internal import ZenTermCore

public enum Direction: Sendable, Hashable {
    case left, right, up, down

    public var opposite: Direction {
        switch self {
        case .left: return .right
        case .right: return .left
        case .up: return .down
        case .down: return .up
        }
    }
}

/// The closest pane straight in `direction` from `from`, or nil. A diagonal pane never qualifies.
public func nearestLeaf(from: PaneID, frames: [PaneID: CGRect], direction: Direction) -> PaneID? {
    paneNearestLeaf(
        from: Int64(from.raw), frames: PaneCoreBridge.frameEntries(frames), direction: direction.coreDirection
    ).map { PaneID(Int($0)) }
}

/// Whether `candidate` passes the same straight-neighbor filter `nearestLeaf` uses.
public func lies(
    _ candidate: PaneID, inDirection direction: Direction,
    from origin: PaneID, frames: [PaneID: CGRect]
) -> Bool {
    paneLiesInDirection(
        candidate: Int64(candidate.raw), direction: direction.coreDirection, origin: Int64(origin.raw),
        frames: PaneCoreBridge.frameEntries(frames))
}
