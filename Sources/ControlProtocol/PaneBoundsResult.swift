/// A pane's address, token and bounds, as `view` gives them.
public struct PaneBoundsResult: ControlPayload, Equatable {
    public let pane: Int
    public let address: String?
    public let bounds: ListResult.Bounds

    public init(pane: Int, address: String? = nil, bounds: ListResult.Bounds) {
        self.pane = pane
        self.address = address
        self.bounds = bounds
    }
}
