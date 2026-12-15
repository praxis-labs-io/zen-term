import Foundation

/// How `pane.snapshot` drew its PNG: from the window, header and corners included, or from a web pane's page alone,
/// for a page in a tab that is not showing.
public enum SnapshotCapture: String, Codable, Sendable {
    case window
    case page
}
