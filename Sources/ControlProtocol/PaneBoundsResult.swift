/// A pane's token and its bounds, as `view` gives them.
public struct PaneBoundsResult: ControlPayload, Equatable {
    public let pane: Int
    public let bounds: ListResult.Bounds

    public init(pane: Int, bounds: ListResult.Bounds) {
        self.pane = pane
        self.bounds = bounds
    }
}
