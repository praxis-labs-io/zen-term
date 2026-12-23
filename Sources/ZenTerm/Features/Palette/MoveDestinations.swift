import TabKit

// A place a move would refuse has no row, since a palette row has no disabled state.
enum MoveDestinations {
    enum Target: Equatable {
        case pane(PaneMove.Destination)
        case workspace(WorkspaceID)
    }

    struct Row: Equatable {
        var title: String
        var detail = ""
        var target: Target
        var searched: [String]
    }

    struct Section: Equatable {
        var title: String
        var rows: [Row]
    }

    struct Source: Equatable {
        var tab: TabID
        var workspace: WorkspaceID
        var drawer: DrawerEdge?
        var layoutTakesPane = true
        var takesNewTabHere = true
        var occupants: [DrawerEdge: String]
        var scratchOccupant: String?
        // The pane's parent agent, nil when a move to its float would be refused.
        var floatAgent: String?
    }

    struct Workspace: Equatable {
        var id: WorkspaceID
        var name: String
        var machine: String?
        var tabs: [Tab]
    }

    struct Tab: Equatable {
        var id: TabID
        var title: String
        var takesPane: Bool
    }

    static let thisTabHeading = "This Tab"
    static let newHeading = "New"
    static let tabsHeading = "Tabs"
    static let workspacesHeading = "Workspaces"
    static let newTabTitle = "New Tab"
    static let layoutTitle = "Tab Layout"
    static let scratchTitle = "Scratch"
    static let floatTitle = "Float"

    static func title(of edge: DrawerEdge) -> String {
        switch edge {
        case .bottom: "Bottom Drawer"
        case .right: "Right Drawer"
        }
    }

    static func forPane(_ source: Source, in workspaces: [Workspace], recent: [TabID]) -> [Section] {
        guard let home = workspaces.first(where: { $0.id == source.workspace }) else { return [] }
        let reachable = workspaces.filter { $0.machine == home.machine }
        return [
            Section(title: thisTabHeading, rows: thisTab(source)),
            Section(title: newHeading, rows: newTabs(source, home: home, among: reachable)),
            Section(title: tabsHeading, rows: otherTabs(source, among: reachable, recent: recent)),
        ].filter { !$0.rows.isEmpty }
    }

    static func forTab(in source: WorkspaceID, among workspaces: [Workspace]) -> [Section] {
        guard let home = workspaces.first(where: { $0.id == source }) else { return [] }
        let rows = workspaces.filter { $0.machine == home.machine && $0.id != source }.map {
            Row(title: $0.name, target: .workspace($0.id), searched: [$0.name])
        }
        return rows.isEmpty ? [] : [Section(title: workspacesHeading, rows: rows)]
    }

    private static func thisTab(_ source: Source) -> [Row] {
        var rows: [Row] = []
        if source.drawer != nil, source.layoutTakesPane {
            rows.append(
                Row(title: layoutTitle, target: .pane(.tab(source.tab)), searched: [layoutTitle]))
        }
        for edge in [DrawerEdge.bottom, .right] where source.drawer != edge {
            rows.append(container(title(of: edge), holding: source.occupants[edge], as: .drawer(edge, of: source.tab)))
        }
        return rows
            + [container(scratchTitle, holding: source.scratchOccupant, as: .scratch(of: source.tab))]
            + (source.floatAgent.map {
                [
                    Row(
                        title: floatTitle, detail: "Of \($0)", target: .pane(.float(over: nil)),
                        searched: [floatTitle, $0])
                ]
            } ?? [])
    }

    private static func container(
        _ title: String, holding occupant: String?, as destination: PaneMove.Destination
    ) -> Row {
        Row(
            title: title, detail: occupant.map { "Swaps With \($0)" } ?? "", target: .pane(destination),
            searched: [title] + [occupant].compactMap { $0 })
    }

    private static func newTabs(_ source: Source, home: Workspace, among reachable: [Workspace]) -> [Row] {
        let here =
            source.takesNewTabHere
            ? [Row(title: newTabTitle, target: .pane(.newTab(in: nil)), searched: [newTabTitle, home.name])] : []
        return here
            + reachable.filter { $0.id != home.id }.map {
                let title = "\(newTabTitle) in \($0.name)"
                return Row(title: title, target: .pane(.newTab(in: $0.id)), searched: [title])
            }
    }

    private static func otherTabs(_ source: Source, among reachable: [Workspace], recent: [TabID]) -> [Row] {
        let listed = reachable.flatMap { workspace in workspace.tabs.map { (workspace: workspace.name, tab: $0) } }
            .filter { $0.tab.id != source.tab && $0.tab.takesPane }
        let rank = Dictionary(recent.enumerated().map { ($1, $0) }) { first, _ in first }
        return listed.enumerated()
            .sorted {
                let a = rank[$0.element.tab.id] ?? recent.count
                let b = rank[$1.element.tab.id] ?? recent.count
                return a == b ? $0.offset < $1.offset : a < b
            }
            .map { _, entry in
                Row(
                    title: entry.tab.title, detail: entry.workspace, target: .pane(.tab(entry.tab.id)),
                    searched: [entry.tab.title, entry.workspace, "\(entry.workspace) \(entry.tab.title)"])
            }
    }

    // Each section keeps its order, so the recent tabs stay first among the matches.
    static func matching(_ query: String, in sections: [Section]) -> [Section] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return sections }
        return sections.compactMap { section in
            let rows = section.rows.filter { row in
                row.searched.contains { FuzzyMatch.score(query, $0) != nil }
            }
            return rows.isEmpty ? nil : Section(title: section.title, rows: rows)
        }
    }
}
