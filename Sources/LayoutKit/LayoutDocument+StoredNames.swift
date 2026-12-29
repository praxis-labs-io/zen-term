// An older app or zen, here or on another Mac, stored names with their line breaks. The initializers clean a name, and
// the synthesized decoders skip them.
extension LayoutDocument {
    static func namedOnOneLine(_ workspace: Workspace) -> Workspace {
        Workspace(
            key: workspace.key, folder: workspace.folder, configured: workspace.configured, name: workspace.name,
            pinnedName: workspace.pinnedName, worktree: workspace.worktree, tabs: workspace.tabs.map(namedOnOneLine))
    }

    private static func namedOnOneLine(_ tab: Tab) -> Tab {
        Tab(
            key: tab.key, name: tab.name, panes: tab.panes, drawers: tab.drawers, scratch: tab.scratch,
            floats: tab.floats, recipe: tab.recipe
        ).mapTerminals { terminal in
            var terminal = terminal
            terminal.record = terminal.record.map {
                Record(name: $0.name, parent: $0.parent, outlivesParent: $0.outlivesParent)
            }
            return terminal
        }
    }
}
