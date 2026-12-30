import AppLog
import CryptoKit
import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import WorktreeKit

// The windows a launch opens from the layout document, this Mac's view state and the workspaces file.
nonisolated struct LayoutRestore {
    struct Window {
        let frame: CGRect?
        let sidebarDocked: Bool?
        let machineScope: SidebarMachineScope?
        let workspaces: [RestoredWorkspace]
        let activeWorkspace: Int
    }

    // Another machine's workspaces, addressed as this Mac's server names them.
    struct MachineWorkspaces: Equatable, Sendable {
        let machineID: String
        let name: String?
        let workspaces: [LayoutDocument.Workspace]
    }

    struct RestoredWorkspace {
        let layout: LayoutDocument.Workspace
        let machineID: String?
        let config: Workspace?
        let origin: WorktreeOrigin?
        let view: LayoutViewMemory.Workspace?
        // By tab key, the focused pane's position in the tree a restore builds.
        let focusedPanes: [UUID: Int]

        var folder: URL { URL(fileURLWithPath: layout.folder) }

        // This Mac's workspaces file does not hold another machine's, so its document keeps the flag.
        var isConfigured: Bool { machineID == nil ? config != nil : layout.configured }

        var recipeWait: MachineRecipes.Wait? { machineID != nil && layout.configured ? .connect : nil }

        // Another machine's tab keeps its document's recipe until that machine's workspaces file can be read.
        func recipeTab(of tab: LayoutDocument.Tab) -> Int? {
            guard recipeWait == nil else { return tab.recipe?.tab }
            return tab.recipe.flatMap { config?.tabs.indices.contains($0.tab) == true ? $0.tab : nil }
        }

        var activeTab: Int { view?.activeTab.flatMap { key in layout.tabs.firstIndex { $0.key == key } } ?? 0 }

        func view(of tab: LayoutDocument.Tab) -> LayoutViewMemory.Tab? { view?.tabs.first { $0.key == tab.key } }

        func focusedPane(of tab: LayoutDocument.Tab) -> Int { focusedPanes[tab.key] ?? 0 }
    }

    // A running terminal no pane shows. `workspace` is its label's, or for one with no label the workspace its folder is in.
    struct Orphan: Equatable {
        var terminal: LayoutDocument.Terminal
        let workspace: UUID?
        let tab: UUID?
        var placement: PanePlacement?
        // Nil for this Mac's own terminal.
        var machineID: String?
        var title: String?
        // The workspace whose window a new workspace opens in, from `zen.opened-from`.
        var openedFrom: UUID?
        var hasParent = false
        // A helper float a `--machine` run started waits on its parent's tab in another machine's document.
        var parentElsewhere = false
        // The core id of the server whose app started it, from `zen.started-by`.
        var startedBy: String?

        // A parentless non-float has no row in the Agents list, so hiding it in a float leaves it unreachable.
        var opensAsFloat: Bool { placement == .float || hasParent }

        func reopeningItsGoneTab(into workspace: UUID?) -> Orphan {
            Orphan(
                terminal: terminal, workspace: workspace, tab: tab.map { Self.reopenedKey(of: $0) } ?? UUID(),
                placement: .tab, machineID: machineID, title: title, hasParent: hasParent)
        }

        // Hashed from the gone key, so every Mac opens the same tab and no key derives back to the gone one.
        static func reopenedKey(of gone: UUID, for address: String? = nil) -> UUID {
            let suffix = address.map { ":\($0)" } ?? ""
            var bytes = Array(SHA256.hash(data: Data("zen.reopened-tab:\(gone.uuidString)\(suffix)".utf8)).prefix(16))
            bytes[6] = bytes[6] & 0x0F | 0x80
            bytes[8] = bytes[8] & 0x3F | 0x80
            return UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        }

        // Only in the tab `zen.tab` names, so a split lands under the same tab key on every Mac.
        @MainActor
        func splitTarget(among tabs: [TabController], addressOf: (TerminalSurface) -> String?)
            -> (tab: TabController, pane: PaneHandle)?
        {
            guard case .beside(let target, _)? = placement, let key = tab,
                let holder = tabs.first(where: { $0.key == key }),
                let pane = holder.treePane(showing: target, of: addressOf)
            else { return nil }
            return (holder, pane)
        }
    }

    let windows: [Window]
    let orphans: [Orphan]
    let scratchByTab: [UUID: [LiveTerminal]]
    // A tool float is no pane, so its terminal is stray, as is a Scratch with no tab.
    let strayScratch: [String]
    // Running drawer and float pane terminals of a tab that closed with its last pane.
    let closedWithTab: [String]

    // Repo roots run git, which blocks, so this queue holds it instead of main or a cooperative pool thread.
    static let queue = DispatchQueue(label: "com.zenterm.layout-restore", qos: .userInitiated)

    // Nil `live` is a listing of this Mac's terminals that failed.
    static func resolved(
        document: LayoutDocument, elsewhere: [MachineWorkspaces], live: [LiveTerminal]?,
        liveElsewhere: [LiveTerminal] = [], endedForGood: Set<String>, removed: Set<String>, core: String?,
        views: [LayoutViewMemory.Window], configRoot: URL
    ) async -> LayoutRestore {
        await withCheckedContinuation { answered in
            queue.async {
                answered.resume(
                    returning: LayoutRestore(
                        document: document, elsewhere: elsewhere, live: live, liveElsewhere: liveElsewhere,
                        endedForGood: endedForGood,
                        removed: removed, core: core,
                        views: views, configs: WorkspacesParser.load(from: configRoot)))
            }
        }
    }

    init(
        document: LayoutDocument, elsewhere: [MachineWorkspaces] = [], live: [LiveTerminal]?,
        liveElsewhere: [LiveTerminal] = [], endedForGood: Set<String> = [], removed: Set<String> = [],
        core: String? = nil, views: [LayoutViewMemory.Window], configs: [Workspace],
        repoRoot: (URL) -> URL? = { GitRepo.repoRoot(for: $0, on: .thisMac) }
    ) {
        var document = document
        let listedMachines = Self.machines(of: liveElsewhere.map(\.address) + endedForGood)
        let listsThisMac = live != nil
        let live = live ?? []
        var endedForGood = endedForGood.union(removed)
        if document.isFromAnotherStore(than: core) {
            Log.info(
                "layout document names another server store's terminals, every pane starts fresh", category: .workspace)
            document = document.forgettingTerminals(unlessWrittenBy: core)
            endedForGood = []
        }
        let machineByKey = Dictionary(
            elsewhere.flatMap { machine in machine.workspaces.map { ($0.key, machine) } }
        ) { first, _ in first }
        document = LayoutDocument(
            workspaces: document.workspaces + elsewhere.flatMap(\.workspaces), core: document.core)
        let liveByAddress = Dictionary(live.map { ($0.address, $0) }) { first, _ in first }
        let tokenSources = liveByAddress.merging(liveElsewhere.map { ($0.address, $0) }) { first, _ in first }
        let liveTokens = Set(tokenSources.values.compactMap(Self.token(of:)))
        func listsParents(in workspace: LayoutDocument.Workspace) -> Bool {
            guard let machine = machineByKey[workspace.key] else { return listsThisMac }
            guard let name = machine.name else { return false }
            return Self.machines(of: workspace.tabs.flatMap(\.terminals).compactMap(\.terminal))
                .union([name]).isSubset(of: listedMachines)
        }
        let open = document.workspaces.map {
            Self.closingEnded($0, endedForGood, liveTokens: listsParents(in: $0) ? liveTokens : nil)
        }
        let closed = open.reduce(0) { $0 + $1.closedPanes }
        if closed > 0 {
            Log.info("layout restore closes \(closed) panes whose program exited or was killed", category: .workspace)
        }
        closedWithTab = open.flatMap(\.closedWithTab).filter { liveByAddress[$0] != nil }
        let survivorsByKey = Dictionary(uniqueKeysWithValues: open.map { ($0.workspace.key, $0) })
        let local = open.map(\.workspace).filter { !$0.tabs.isEmpty }.map { Self.reattaching($0, to: tokenSources) }
        let byKey = Dictionary(uniqueKeysWithValues: local.map { ($0.key, $0) })
        func restored(_ layout: LayoutDocument.Workspace, _ view: LayoutViewMemory.Workspace?) -> RestoredWorkspace {
            let (config, origin) =
                machineByKey[layout.key] == nil
                ? Self.config(of: layout, configs: configs, repoRoot: repoRoot) : (nil, Self.origin(of: layout))
            let survivors = survivorsByKey[layout.key]
            return RestoredWorkspace(
                layout: layout, machineID: machineByKey[layout.key]?.machineID, config: config, origin: origin,
                view: view.flatMap { survivors?.view(of: $0) },
                focusedPanes: view.flatMap { survivors?.focusedPanes(in: $0) } ?? [:])
        }
        let listed = Dictionary(uniqueKeysWithValues: local.enumerated().map { ($1.key, $0) })
        var placed = Set<UUID>()
        var windows: [Window] = []
        for view in views {
            let members = view.workspaces.filter { byKey[$0.key] != nil && placed.insert($0.key).inserted }
                .sorted { listed[$0.key, default: 0] < listed[$1.key, default: 0] }
            guard !members.isEmpty else { continue }
            windows.append(
                Window(
                    frame: view.frame, sidebarDocked: view.sidebarDocked, machineScope: view.machineScope,
                    workspaces: members.compactMap { member in byKey[member.key].map { restored($0, member) } },
                    activeWorkspace: members.firstIndex { $0.key == view.activeWorkspace } ?? 0))
        }
        let unplaced = local.filter { !placed.contains($0.key) }.map { restored($0, nil) }
        if !unplaced.isEmpty {
            let last = windows.popLast()
            windows.append(
                Window(
                    frame: last?.frame, sidebarDocked: last?.sidebarDocked, machineScope: last?.machineScope,
                    workspaces: (last?.workspaces ?? []) + unplaced, activeWorkspace: last?.activeWorkspace ?? 0))
        }
        self.windows = windows
        let named = Set(document.workspaces.flatMap { $0.tabs.flatMap(\.terminals).compactMap(\.terminal) })
        let unnamed = live.filter { !named.contains($0.address) }
        let tools = Self.tools(among: unnamed)
        scratchByTab = tools.scratchByTab
        strayScratch = tools.stray
        let folders = local.filter { $0.configured && machineByKey[$0.key] == nil }.map {
            ($0.key, URL(fileURLWithPath: $0.folder))
        }
        orphans = Self.orphans(among: unnamed, configuredFolders: Dictionary(folders) { first, _ in first })
    }

    static func tools(among terminals: [LiveTerminal]) -> (scratchByTab: [UUID: [LiveTerminal]], stray: [String]) {
        var scratchByTab: [UUID: [LiveTerminal]] = [:]
        var stray: [String] = []
        for terminal in terminals where terminal.labels[ServerLabel.tool] != nil {
            guard terminal.labels[ServerLabel.tool] == ServerLabel.scratchTool,
                let tab = terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:))
            else {
                stray.append(terminal.address)
                continue
            }
            scratchByTab[tab, default: []].append(terminal)
        }
        return (scratchByTab, stray)
    }

    static func addressesMissing(from listed: RelaunchTerminals, in document: LayoutDocument) -> Set<String> {
        guard !document.isFromAnotherStore(than: listed.core) else { return [] }
        let recorded = document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }
        return Set(recorded.compactMap(\.terminal))
            .filter { TerminalAddress.machine(of: $0) == nil }
            .subtracting(listed.live.map(\.address))
            .subtracting(listed.endedForGood)
    }

    // Neither Scratch nor a tool float is a pane, so neither is an orphan. Resolves symlinks, so it runs off main.
    static func orphans(among terminals: [LiveTerminal], configuredFolders: [UUID: URL]) -> [Orphan] {
        let folders = configuredFolders.mapValues { $0.resolvingSymlinksInPath().pathComponents }
        func workspace(holding cwd: String) -> UUID? {
            let path = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().pathComponents
            return folders.filter { path.starts(with: $0.value) }.max { $0.value.count < $1.value.count }?.key
        }
        return terminals.filter { $0.labels[ServerLabel.tool] == nil }.map { terminal in
            let token = token(of: terminal)
            let labeled = terminal.labels[ServerLabel.workspace].flatMap(UUID.init(uuidString:))
            let placement = terminal.labels[ServerLabel.place].flatMap(PanePlacement.init(label:))
            let parent = terminal.labels[ServerLabel.parent]
            let infers = token == nil && placement != .workspace
            return Orphan(
                terminal: LayoutDocument.Terminal(cwd: terminal.cwd, terminal: terminal.address, pane: token),
                workspace: labeled ?? (infers ? workspace(holding: terminal.cwd) : nil),
                tab: terminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)), placement: placement,
                title: terminal.labels[ServerLabel.title],
                openedFrom: terminal.labels[ServerLabel.openedFrom].flatMap(UUID.init(uuidString:)),
                hasParent: parent != nil,
                parentElsewhere: parent?.contains("/") == true,
                startedBy: terminal.labels[ServerLabel.startedBy])
        }
    }

    private struct Survivors {
        var workspace: LayoutDocument.Workspace
        let saved: [LayoutDocument.Tab]
        var closedPanes = 0
        var closedWithTab: [String] = []
        // By tab key, the saved tree positions of the panes the restore keeps.
        var panesLeft: [UUID: [Int]] = [:]

        init(workspace: LayoutDocument.Workspace) {
            self.workspace = workspace
            saved = workspace.tabs
        }

        // A tab that closed hands the view to the one after it, as closing it in a running app does.
        func view(of view: LayoutViewMemory.Workspace) -> LayoutViewMemory.Workspace {
            let activeTab = view.activeTab.flatMap {
                Self.following($0, in: saved.map(\.key), left: Set(workspace.tabs.map(\.key)))
            }
            return LayoutViewMemory.Workspace(key: view.key, activeTab: activeTab, tabs: view.tabs)
        }

        // By position, since a recipe's main pane that stays to rerun its command has no address left to match.
        func focusedPanes(in view: LayoutViewMemory.Workspace) -> [UUID: Int] {
            let savedByKey = Dictionary(saved.map { ($0.key, $0) }) { first, _ in first }
            var focused: [UUID: Int] = [:]
            for tab in workspace.tabs {
                guard let address = view.tabs.first(where: { $0.key == tab.key })?.focusedPane,
                    let index = savedByKey[tab.key]?.panes.terminals.firstIndex(where: { $0.terminal == address }),
                    let left = panesLeft[tab.key]
                else { continue }
                focused[tab.key] = left.firstIndex { $0 >= index } ?? max(left.count - 1, 0)
            }
            return focused
        }

        private static func following<Item: Hashable>(_ item: Item, in order: [Item], left: Set<Item>) -> Item? {
            guard !left.contains(item), let index = order.firstIndex(of: item) else {
                return left.contains(item) ? item : nil
            }
            return order[index...].first(where: left.contains) ?? order[..<index].last(where: left.contains)
        }
    }

    // A running app closes a pane when its program exits, and a page with its parent, so a relaunch does too.
    // Nil `liveTokens` closes no page: the listing lacks the workspace's machine, and a close is written to every Mac.
    private static func closingEnded(
        _ workspace: LayoutDocument.Workspace, _ ended: Set<String>, liveTokens: Set<Int>?
    ) -> Survivors {
        func isEnded(_ terminal: LayoutDocument.Terminal) -> Bool {
            guard terminal.page != nil else { return terminal.terminal.map(ended.contains) ?? false }
            guard let liveTokens, let record = terminal.record else { return false }
            return PaneRecord(name: record.name, parent: record.parent, outlivesParent: record.outlivesParent)
                .closes { !liveTokens.contains($0) }
        }
        var survivors = Survivors(workspace: workspace)
        survivors.workspace.tabs = []
        for tab in workspace.tabs {
            let main = tab.recipe?.mainPane
            var next = 0
            var left: [Int] = []
            func surviving(_ pane: LayoutDocument.Pane) -> LayoutDocument.Pane? {
                switch pane {
                case .leaf(var terminal):
                    defer { next += 1 }
                    guard isEnded(terminal) else {
                        left.append(next)
                        return pane
                    }
                    guard next == main, terminal.page == nil else { return nil }
                    left.append(next)
                    terminal.terminal = nil
                    return .leaf(terminal)
                case .split(let axis, let ratio, let a, let b):
                    let a = surviving(a)
                    let b = surviving(b)
                    guard let a, let b else { return a ?? b }
                    return .split(axis: axis, ratio: ratio, a: a, b: b)
                }
            }
            let panes = surviving(tab.panes)
            survivors.closedPanes += next - left.count
            guard let panes else {
                survivors.closedWithTab += tab.terminals.compactMap(\.terminal)
                continue
            }
            var tab = tab
            tab.panes = panes
            if let bottom = tab.drawers.bottom, isEnded(bottom) { tab.drawers.bottom = nil }
            if let right = tab.drawers.right, isEnded(right) { tab.drawers.right = nil }
            if let scratch = tab.scratch, isEnded(scratch) { tab.scratch = nil }
            tab.floats.removeAll { isEnded($0.pane) }
            tab.recipe = tab.recipe.map { recipe in
                LayoutDocument.Recipe(tab: recipe.tab, mainPane: recipe.mainPane.flatMap(left.firstIndex(of:)))
            }
            survivors.workspace.tabs.append(tab)
            survivors.panesLeft[tab.key] = left
        }
        return survivors
    }

    private static func machines(of addresses: [String]) -> Set<String> {
        Set(addresses.compactMap(TerminalAddress.machine(of:)))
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
                if terminal.terminal?.contains("/") == true || terminal.page != nil { return terminal }
                terminal.record = nil
                return terminal
            }
            terminal.pane = token(of: running)
            return terminal
        }
        var workspace = workspace
        workspace.tabs = workspace.tabs.map { $0.mapTerminals(resolved) }
        return workspace
    }

    // Another machine's folders and repos are not on this Mac, so its worktree keeps what its document says.
    private static func origin(of layout: LayoutDocument.Workspace) -> WorktreeOrigin? {
        layout.worktree.map { worktree in
            WorktreeOrigin(
                parent: Workspace(
                    title: worktree.parentTitle, path: URL(fileURLWithPath: worktree.parentFolder), tabs: [], env: [:]),
                worktree: Worktree(
                    path: URL(fileURLWithPath: layout.folder), branch: worktree.name, head: "", isLocked: false))
        }
    }

    static func config(
        of layout: LayoutDocument.Workspace, configs: [Workspace], repoRoot: (URL) -> URL?
    ) -> (Workspace?, WorktreeOrigin?) {
        let folder = URL(fileURLWithPath: layout.folder).standardizedFileURL
        guard let worktree = layout.worktree else {
            guard layout.configured else { return (nil, nil) }
            return (configs.first { $0.path.standardizedFileURL.path == folder.path }, nil)
        }
        let parentFolder = URL(fileURLWithPath: worktree.parentFolder).standardizedFileURL
        let parent =
            configs.first { $0.path.standardizedFileURL.path == parentFolder.path }
            ?? Workspace(title: worktree.parentTitle, path: parentFolder, tabs: [], env: [:])
        let checkout = Worktree(
            path: repoRoot(folder) ?? folder, branch: worktree.name, head: "", isLocked: false)
        let origin = WorktreeOrigin(parent: parent, worktree: checkout)
        guard layout.configured else { return (nil, origin) }
        return (RepoPickerOverlay.workspace(for: checkout, parent: parent, repoRoot: repoRoot(parentFolder)), origin)
    }
}
