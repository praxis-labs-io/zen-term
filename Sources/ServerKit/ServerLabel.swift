import Foundation

/// The labels a pane's zen-server terminal carries, so a relaunch, another Mac and zen can tell whose it is and where it
/// goes.
public enum ServerLabel {
    /// The workspace key of the pane's workspace.
    public static let workspace = "zen.workspace"
    /// The tab key of the pane's tab.
    public static let tab = "zen.tab"
    /// Where an app places a terminal zen made: `float`, `tab`, `workspace`, `right:<address>` or
    /// `down:<address>`.
    public static let place = "zen.place"
    /// The name a `workspace` placement gives the workspace it makes.
    public static let title = "zen.title"
    /// The workspace key of the pane that asked for a `workspace` placement, whose window the new workspace opens in.
    public static let openedFrom = "zen.opened-from"
    /// The pane's `$ZEN_PANE` token, which log lines name it by.
    public static let pane = "zen.pane"
    /// The core id of the server whose app started the terminal. Each app mints its own pane tokens, so `zen.pane`
    /// names a pane only among the terminals this label gives one starter.
    public static let startedBy = "zen.started-by"
    /// The pane's name, unique among its server's live terminals.
    public static let name = "zen.name"
    /// The token of the pane whose program started this one. A run carrying it names that pane's terminal as the new
    /// terminal's parent. The server holds the parent's address, and a pane reads the token.
    public static let parent = "zen.parent"
    /// Marks a terminal that keeps running after its parent's program ends, as `true`.
    public static let outlivesParent = "zen.outlive-parent"
    /// Marks a terminal `zen pane run --keep` started, whose shell stays once its command ends, as `true`.
    public static let kept = "zen.kept"
    /// The labels that hold a name someone gave, which `ServerTerminal` reads on one line.
    static let names: Set<String> = [name, title]
    /// The labels that make a pane's record.
    public static let record: Set<String> = [name, parent, outlivesParent]
    /// Marks a terminal whose agent ended a turn nobody has seen, as `true`.
    public static let turnUnseen = "zen.turn-unseen"
    /// Marks a tool float's terminal with the tool's id.
    public static let tool = "zen.tool"
    /// Scratch's tool id. A relaunch finds by this label and its tab a Scratch terminal the layout does not name.
    public static let scratchTool = "scratch"

    /// The labels placing a pane in `tab` of `workspace`.
    public static func forPane(tab: UUID?, workspace: UUID?) -> [String: String] {
        var labels: [String: String] = [:]
        labels[Self.workspace] = workspace?.uuidString
        labels[Self.tab] = tab?.uuidString
        return labels
    }

    /// `forPane` for a terminal already running, which stops being a tool's. The server removes a label sent empty.
    public static func movingToPane(tab: UUID?, workspace: UUID?) -> [String: String] {
        forPane(tab: tab, workspace: workspace).merging([tool: ""]) { $1 }
    }

    /// The labels of tool `id`'s float in `tab` of `workspace`.
    public static func forTool(_ id: String = scratchTool, tab: UUID?, workspace: UUID?) -> [String: String] {
        forPane(tab: tab, workspace: workspace).merging([tool: id]) { $1 }
    }
}
