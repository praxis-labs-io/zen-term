/// The PNG `pane.snapshot` wrote: the pane, the file, its size in pixels and the window's backing scale, so
/// `width / scale` is the pane's width in points.
public struct SnapshotResult: ControlPayload, Equatable {
    public let pane: Int
    public let path: String
    public let width: Int
    public let height: Int
    public let scale: Double

    public init(pane: Int, path: String, width: Int, height: Int, scale: Double) {
        self.pane = pane
        self.path = path
        self.width = width
        self.height = height
        self.scale = scale
    }
}
