/// A move through a web pane's history.
public enum PageNavigation: String, Codable, Sendable, CaseIterable {
    case back
    case forward
    case reload
}
