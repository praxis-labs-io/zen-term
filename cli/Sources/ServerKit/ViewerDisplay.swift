import Foundation

/// How the viewer draws: the server answers a program's color and cell-size queries from it.
public struct ViewerDisplay: Sendable, Equatable {
    /// `#rrggbb`.
    public var background: String?
    public var foreground: String?
    public var cursor: String?
    /// Cell size in pixels.
    public var cellWidth: Int?
    public var cellHeight: Int?
    /// Palette colors as `#rrggbb`, from index 0. The server keeps its built-in colors past the last one.
    public var palette: [String]?

    public init(
        background: String? = nil, foreground: String? = nil, cursor: String? = nil, cellWidth: Int? = nil,
        cellHeight: Int? = nil, palette: [String]? = nil
    ) {
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.palette = palette
    }

    var json: [String: Any] {
        var out: [String: Any] = [:]
        out["bg"] = background
        out["fg"] = foreground
        out["cursor"] = cursor
        if let cellWidth, let cellHeight { out["cell"] = [cellWidth, cellHeight] }
        out["palette"] = palette
        return out
    }

}
