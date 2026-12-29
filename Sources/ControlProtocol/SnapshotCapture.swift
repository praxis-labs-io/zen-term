import Foundation

/// How `pane.snapshot` drew its PNG: from the window, header and corners included, or from a page alone,
/// for a page in a tab that is not showing, one with a viewport and one element of a page.
public enum SnapshotCapture: String, Codable, Sendable {
    case window
    case page
}
