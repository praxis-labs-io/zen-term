import Foundation

/// The PNG `pane.snapshot` wrote: the pane, the file, how it was drawn, its size in pixels and its scale, so
/// `width / scale` is its width in points. `png` holds the file's bytes for a caller on another machine, which can't
/// read this Mac's file. An answer without `capture` is a window capture.
public struct SnapshotResult: ControlPayload, Equatable {
    public let pane: Int
    public let address: String?
    public let path: String
    public let capture: SnapshotCapture
    public let width: Int
    public let height: Int
    public let scale: Double
    public let png: Data?

    public init(
        pane: Int, address: String? = nil, path: String, capture: SnapshotCapture = .window, width: Int, height: Int,
        scale: Double, png: Data? = nil
    ) {
        self.pane = pane
        self.address = address
        self.path = path
        self.capture = capture
        self.width = width
        self.height = height
        self.scale = scale
        self.png = png
    }

    /// The same snapshot, written to `path` instead.
    public func written(to path: String) -> SnapshotResult {
        SnapshotResult(
            pane: pane, address: address, path: path, capture: capture, width: width, height: height, scale: scale)
    }

    private enum CodingKeys: String, CodingKey {
        case pane, address, path, capture, width, height, scale, png
    }

    // An app from before page captures answers without `capture`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pane = try container.decode(Int.self, forKey: .pane)
        address = try container.decodeIfPresent(String.self, forKey: .address)
        path = try container.decode(String.self, forKey: .path)
        capture = try container.decodeIfPresent(SnapshotCapture.self, forKey: .capture) ?? .window
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        scale = try container.decode(Double.self, forKey: .scale)
        png = try container.decodeIfPresent(Data.self, forKey: .png)
    }
}
