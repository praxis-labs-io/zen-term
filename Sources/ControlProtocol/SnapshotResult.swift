import Foundation

/// The PNG `pane.snapshot` wrote: the pane, the file, its size in pixels and the window's backing scale, so
/// `width / scale` is the pane's width in points. `png` holds the file's bytes for a caller on another machine,
/// which can't read this Mac's file.
public struct SnapshotResult: ControlPayload, Equatable {
    public let pane: Int
    public let address: String?
    public let path: String
    public let width: Int
    public let height: Int
    public let scale: Double
    public let png: Data?

    public init(
        pane: Int, address: String? = nil, path: String, width: Int, height: Int, scale: Double, png: Data? = nil
    ) {
        self.pane = pane
        self.address = address
        self.path = path
        self.width = width
        self.height = height
        self.scale = scale
        self.png = png
    }

    /// The same snapshot, written to `path` instead.
    public func written(to path: String) -> SnapshotResult {
        SnapshotResult(pane: pane, address: address, path: path, width: width, height: height, scale: scale)
    }
}
