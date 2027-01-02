/// What `pane.arrange` does to the row or column that holds a pane.
public enum PaneArrangement: String, Codable, Sendable, CaseIterable {
    /// Reverses the nearest column, top to bottom.
    case flipVertical = "flip_vertical"
    /// Reverses the nearest row, left to right.
    case flipHorizontal = "flip_horizontal"
    case equalize
    /// Equalizes every row and column in the tab.
    case equalizeAll = "equalize_all"
}
