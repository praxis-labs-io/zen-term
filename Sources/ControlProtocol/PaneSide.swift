/// A direction in a tab's layout: the way `pane.move` steps a pane, or the side it puts one on.
public enum PaneSide: String, Codable, Sendable, CaseIterable {
    case left, right, up, down
}
