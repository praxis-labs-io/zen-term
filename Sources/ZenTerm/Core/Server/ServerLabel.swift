import Foundation
import TerminalKit

// The labels a pane's zen-server terminal carries, so a relaunch can tell whose it is and where it went.
nonisolated enum ServerLabel {
    static let workspace = "zen.workspace"
    static let tab = "zen.tab"
    static let place = "zen.place"
    // The name of the workspace a `workspace` placement opens.
    static let title = "zen.title"
    static let pane = TerminalServer.paneLabel
    static let name = "zen.name"
    static let parent = TerminalServer.parentLabel
    static let outlivesParent = TerminalServer.outlivesParentLabel
    static let record: Set<String> = [name, parent, outlivesParent]
    static let tool = "zen.tool"
    // Scratch is no pane and the layout never holds it, so a relaunch finds its terminal by this label and its tab.
    static let scratchTool = "scratch"

    static func forPane(tab: UUID?, workspace: UUID?) -> [String: String] {
        var labels: [String: String] = [:]
        labels[Self.workspace] = workspace?.uuidString
        labels[Self.tab] = tab?.uuidString
        return labels
    }

    static func forTool(_ id: String = scratchTool, tab: UUID?, workspace: UUID?) -> [String: String] {
        forPane(tab: tab, workspace: workspace).merging([tool: id]) { $1 }
    }
}
