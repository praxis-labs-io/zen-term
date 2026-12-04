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

    // A running terminal no pane in the document names: a pane opened too soon before a crash for any write to hold it.
    struct Orphan: Equatable {
        let terminal: LayoutDocument.Terminal
        let workspace: UUID?
        let tab: UUID?
    }

    let windows: [Window]
    let orphans: [Orphan]
    // A Scratch terminal left running, by the key of the tab whose Scratch it was.
    let scratch: [UUID: String]
    // Scratch terminals no tab can take: one with no tab label, or a second one for a tab.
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
        var scratch: [UUID: String] = [:]
        var strayScratch: [String] = []
        for terminal in unnamed where terminal.labels[ServerLabel.tool] == ServerLabel.scratchTool {
            guard let tab = terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)), scratch[tab] == nil else {
                strayScratch.append(terminal.address)
                continue
            }
            scratch[tab] = terminal.address
        }
        self.scratch = scratch
        self.strayScratch = strayScratch
        orphans = unnamed.compactMap { terminal in
            guard let token = Self.token(of: terminal) else { return nil }
            return Orphan(
                terminal: LayoutDocument.Terminal(cwd: terminal.cwd, terminal: terminal.address, pane: token),
                workspace: terminal.labels[ServerLabel.workspace].flatMap(UUID.init(uuidString:)),
                tab: terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
        }
    }

    private static func token(of terminal: LiveTerminal) -> Int? {
        terminal.labels[ServerLabel.pane].flatMap(Int.init)
    }

    // A terminal still running keeps its address and takes the token its program holds. A gone one keeps neither, so
    // no program that outlived it can reach the fresh shell by its old token.
    private static func reattaching(
        _ workspace: LayoutDocument.Workspace, to live: [String: LiveTerminal]
    ) -> LayoutDocument.Workspace {
        func resolved(_ terminal: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
            var terminal = terminal
            guard let running = terminal.terminal.flatMap({ live[$0] }) else {
                terminal.terminal = nil
                terminal.pane = nil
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
