/// The way `pane.move` moves a pane in its tab's layout.
public enum PaneSide: String, Codable, Sendable, CaseIterable {
    case left, right, up, down
}
