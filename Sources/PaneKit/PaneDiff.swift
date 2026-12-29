internal import ZenTermCore

public struct PaneDiff: Equatable, Sendable {
    public let created: [PaneID]
    public let removed: [PaneID]
    public let retained: [PaneID]
}

public func paneDiff(from old: [PaneID], to new: [PaneID]) -> PaneDiff {
    ZenTermCore.paneDiff(old: old.map { Int64($0.raw) }, new: new.map { Int64($0.raw) }).paneDiffValue
}
