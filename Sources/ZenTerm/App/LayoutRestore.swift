import AppLog
import Foundation
import TerminalKit

// The windows a launch opens from the layout document, this Mac's view state and the workspaces file.
struct LayoutRestore {
    struct Window {
        let frame: CGRect?
        let sidebarDocked: Bool?
        let workspaces: [RestoredWorkspace]
        let activeWorkspace: Int
    }

    struct RestoredWorkspace {
        let layout: LayoutDocument.Workspace
        let config: Workspace?
        let origin: WorktreeOrigin?
        let view: LayoutViewMemory.Workspace?

        var folder: URL { URL(fileURLWithPath: layout.folder) }
    }

    // A running terminal no pane shows. `workspace` is its label's, or for one with no label the workspace its folder is in.
    struct Orphan: Equatable {
        let terminal: LayoutDocument.Terminal
        let workspace: UUID?
        let tab: UUID?
    }

    let windows: [Window]
    let orphans: [Orphan]
    let scratchByTab: [UUID: String]
    let strayScratch: [String]

    // Walks folders for repo roots, so it runs off main.
    init(
        document: LayoutDocument, live: [LiveTerminal], views: [LayoutViewMemory.Window], configs: [Workspace],
        repoRoot: (URL) -> URL? = { GitRepo.repoRoot(for: $0) }
    ) {
        let hosted = document.workspaces.filter { $0.host != nil }.count
        if hosted > 0 { Log.info("layout restore skips \(hosted) SSH host workspaces", category: .workspace) }
        let liveByAddress = Dictionary(live.map { ($0.address, $0) }) { first, _ in first }
        let local = document.workspaces.filter { $0.host == nil }.map { Self.reattaching($0, to: liveByAddress) }
        let byKey = Dictionary(uniqueKeysWithValues: local.map { ($0.key, $0) })
        func restored(_ layout: LayoutDocument.Workspace, _ view: LayoutViewMemory.Workspace?) -> RestoredWorkspace {
            let (config, origin) = Self.config(of: layout, configs: configs, repoRoot: repoRoot)
            return RestoredWorkspace(layout: layout, config: config, origin: origin, view: view)
        }
        var placed = Set<UUID>()
        var windows: [Window] = []
        for view in views {
            let members = view.workspaces.filter { byKey[$0.key] != nil && placed.insert($0.key).inserted }
            guard !members.isEmpty else { continue }
            windows.append(
                Window(
                    frame: view.frame, sidebarDocked: view.sidebarDocked,
                    workspaces: members.compactMap { member in byKey[member.key].map { restored($0, member) } },
                    activeWorkspace: members.firstIndex { $0.key == view.activeWorkspace } ?? 0))
        }
        let unplaced = local.filter { !placed.contains($0.key) }.map { restored($0, nil) }
        if !unplaced.isEmpty {
            let last = windows.popLast()
            windows.append(
                Window(
                    frame: last?.frame, sidebarDocked: last?.sidebarDocked,
                    workspaces: (last?.workspaces ?? []) + unplaced, activeWorkspace: last?.activeWorkspace ?? 0))
        }
        self.windows = windows
        let named = Set(document.workspaces.flatMap { $0.tabs.flatMap(\.terminals).compactMap(\.terminal) })
        let unnamed = live.filter { !named.contains($0.address) }
        var scratchByTab: [UUID: String] = [:]
        var strayScratch: [String] = []
        for terminal in unnamed where terminal.labels[ServerLabel.tool] == ServerLabel.scratchTool {
            guard let tab = terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)), scratchByTab[tab] == nil
            else {
                strayScratch.append(terminal.address)
                continue
            }
            scratchByTab[tab] = terminal.address
        }
        self.scratchByTab = scratchByTab
        self.strayScratch = strayScratch
        let folders = local.filter(\.configured).map { ($0.key, URL(fileURLWithPath: $0.folder)) }
        orphans = Self.orphans(among: unnamed, configuredFolders: Dictionary(folders) { first, _ in first })
    }

    // Scratch belongs to its tab, so it is never an orphan. Resolves symlinks, so it runs off main.
    static func orphans(among terminals: [LiveTerminal], configuredFolders: [UUID: URL]) -> [Orphan] {
        let folders = configuredFolders.mapValues { $0.resolvingSymlinksInPath().pathComponents }
        func workspace(holding cwd: String) -> UUID? {
            let path = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().pathComponents
            return folders.filter { path.starts(with: $0.value) }.max { $0.value.count < $1.value.count }?.key
        }
        return terminals.filter { $0.labels[ServerLabel.tool] != ServerLabel.scratchTool }.map { terminal in
            let token = token(of: terminal)
            let labeled = terminal.labels[ServerLabel.workspace].flatMap(UUID.init(uuidString:))
            return Orphan(
                terminal: LayoutDocument.Terminal(cwd: terminal.cwd, terminal: terminal.address, pane: token),
                workspace: labeled ?? (token == nil ? workspace(holding: terminal.cwd) : nil),
                tab: terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
        }
    }

    private static func token(of terminal: LiveTerminal) -> Int? {
        terminal.labels[ServerLabel.pane].flatMap(Int.init)
    }

    // A terminal still running takes the token its program holds. A gone one keeps only its address, so the relaunch
    // logs its pane started fresh, and no program that outlived it can reach the fresh shell by its old token.
    private static func reattaching(
        _ workspace: LayoutDocument.Workspace, to live: [String: LiveTerminal]
    ) -> LayoutDocument.Workspace {
        func resolved(_ terminal: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
            var terminal = terminal
            guard let running = terminal.terminal.flatMap({ live[$0] }) else {
                terminal.pane = nil
                terminal.record = nil
                return terminal
            }
            terminal.pane = token(of: running) ?? terminal.pane
            return terminal
        }
        var workspace = workspace
        workspace.tabs = workspace.tabs.map { $0.mapTerminals(resolved) }
        return workspace
    }

    private static func config(
        of layout: LayoutDocument.Workspace, configs: [Workspace], repoRoot: (URL) -> URL?
    ) -> (Workspace?, WorktreeOrigin?) {
        let folder = URL(fileURLWithPath: layout.folder).standardizedFileURL
        guard let worktree = layout.worktree else {
            guard layout.configured else { return (nil, nil) }
            return (configs.first { $0.path.standardizedFileURL == folder }, nil)
        }
        let parentFolder = URL(fileURLWithPath: worktree.parentFolder).standardizedFileURL
        let parent =
            configs.first { $0.path.standardizedFileURL == parentFolder }
            ?? Workspace(title: worktree.parentTitle, path: parentFolder, tabs: [], env: [:])
        let checkout = Worktree(
            path: repoRoot(folder) ?? folder, branch: worktree.name, head: "", isLocked: false)
        let origin = WorktreeOrigin(parent: parent, worktree: checkout)
        guard layout.configured else { return (nil, origin) }
        return (RepoPickerOverlay.workspace(for: checkout, parent: parent, repoRoot: repoRoot(parentFolder)), origin)
    }
}
