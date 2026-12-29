import ControlProtocol

/// `zen list --pretty`: one indented line per window, workspace, tab and pane.
enum ListTree {
    private static let gap = "  "

    // `caller` is the argument of the pane zen runs in, marked `you`.
    static func text(_ list: ListResult, caller: String? = nil) -> String {
        list.windows.flatMap { lines(window: $0, caller: caller) }.joined(separator: "\n")
    }

    static func text(_ pane: ListResult.Pane) -> String {
        line(pane: pane, depth: 0, caller: nil)
    }

    // With no app the one window has no id, so its workspaces start the tree.
    private static func lines(window: ListResult.Window, caller: String?) -> [String] {
        let workspaces = window.workspaces.flatMap { lines(workspace: $0, caller: caller) }
        guard let id = window.id else { return workspaces.map { String($0.dropFirst(gap.count)) } }
        return [line(0, [id, window.key == true ? "key" : nil])] + workspaces
    }

    private static func lines(workspace: ListResult.Workspace, caller: String?) -> [String] {
        let origin = workspace.worktree.map { "worktree \($0.name) of \($0.parent)" }
        let head = line(
            1,
            [
                workspace.title, workspace.folder, workspace.machine.map { "on \($0)" },
                workspace.active == true ? "active" : nil,
                workspace.configured ? "configured" : nil, origin,
            ])
        return [head] + workspace.tabs.flatMap { lines(tab: $0, caller: caller) }
    }

    private static func lines(tab: ListResult.Tab, caller: String?) -> [String] {
        [line(2, [tab.id, tab.title, tab.active == true ? "active" : nil])]
            + tab.panes.map { line(pane: $0, depth: 3, caller: caller) }
    }

    private static func line(pane: ListResult.Pane, depth: Int, caller: String?) -> String {
        let agent = pane.agent.map { "\($0.name ?? "agent") \($0.state.rawValue)" }
        return line(
            depth,
            [
                pane.argument, pane.argument == caller ? "you" : nil,
                pane.drawer.map { "\($0.rawValue) drawer" },
                pane.float == true ? "float" : nil, pane.kind, pane.name.map { "named \($0)" }, pane.title,
                pane.bounds.map { size($0.width, $0.height) }, pane.boundsIn == .window ? "in window" : nil,
                pane.viewport.map { "viewport \(size($0.width, $0.height))" }, pane.url, pane.file,
                pane.cwd,
                pane.busy ? "busy" : nil, agent,
            ])
    }

    private static func size(_ width: Double, _ height: Double) -> String {
        "\(Int(width.rounded()))×\(Int(height.rounded()))"
    }

    private static func line(_ depth: Int, _ fields: [String?]) -> String {
        let shown = fields.compactMap { $0.map(DisplayName.singleLine) }.filter { !$0.isEmpty }
        return String(repeating: gap, count: depth) + shown.joined(separator: gap)
    }
}
