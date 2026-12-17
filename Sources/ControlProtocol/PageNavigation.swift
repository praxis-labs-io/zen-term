/// A move through a page's history.
public enum PageNavigation: String, Codable, Sendable, CaseIterable {
    case back
    case forward
    case reload
}
