/// What `pane.arrange` does to the row or column that holds a pane.
public enum PaneArrangement: String, Codable, Sendable, CaseIterable {
    /// Reverses the nearest column, top to bottom.
    case flipVertical = "flip_vertical"
    /// Reverses the nearest row, left to right.
    case flipHorizontal = "flip_horizontal"
    /// Turns a row into a column, or a column into a row.
    case rotate
    case equalize
    /// Equalizes every row and column in the tab.
    case equalizeAll = "equalize_all"
}
