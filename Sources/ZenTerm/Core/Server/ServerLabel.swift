import TerminalKit

// The labels a pane's zen-server terminal carries, so a relaunch can tell whose it is and where it went.
nonisolated enum ServerLabel {
    static let workspace = "zen.workspace"
    static let tab = "zen.tab"
    static let pane = TerminalServer.paneLabel
    static let tool = "zen.tool"
    // Scratch is no pane and the layout never holds it, so a relaunch finds its terminal by this label and its tab.
    static let scratchTool = "scratch"
}
