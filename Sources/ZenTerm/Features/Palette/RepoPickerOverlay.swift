import AppKit
import AppLog
import TerminalKit

final class RepoPickerOverlay: PaletteOverlay {
    static let newHintLabel = "New"

    private let onChoose: (Workspace, WorktreeOrigin?) -> Void
    private let onSwitch: (WorkspaceID) -> Void
    private let onReveal: (Int, WorkspaceID) -> Bool
    private let openState: (URL) -> WorkspaceOpenState
    private let onAddWorkspace: () -> Void
    private let onNewWorkspace: (String?) -> Void
    private let onActivateHost: (SSHHostID) -> Void
    private let onOpenOnMachine: (String, Workspace?) -> Void
    private var machineEntries: [WorkspacePickerList.MachineEntries]

    private let entries: [Workspace]
    private let hosts: [SSHHostID]
    private let currentHost: SSHHostID?
    private let hostOpenState: (SSHHostID) -> WorkspaceOpenState
    private var open: [RunningWorkspace]
    private var elsewhere: [RunningWorkspace]
    private var current: WorkspaceID?
    private var listings: [URL: WorktreeListing] = [:]

    /// Cancelled per picker, not queue-wide: another window's picker shares the queue.
    private var refreshes: [GitRepoStatus.RefreshToken] = []
    private(set) var churnProbed: Set<URL>
    private var worktreeRefresh: GitRepoStatus.RefreshToken?
    private var windowCloseObserver: NSObjectProtocol?
    private var worktreeOwners: [URL: URL] = [:]
    private let configuredPaths: Set<URL>
    private var rows: [WorkspacePickerList.Row]
    private let removals: WorktreeRemovalTracker

    init(
        entries: [Workspace], open: [RunningWorkspace] = [], elsewhere: [RunningWorkspace] = [],
        current: WorkspaceID? = nil, hosts: [SSHHostID] = [], currentHost: SSHHostID? = nil,
        removals: WorktreeRemovalTracker = WorktreeRemovalTracker(),
        openState: @escaping (URL) -> WorkspaceOpenState = { _ in .closed },
        hostOpenState: @escaping (SSHHostID) -> WorkspaceOpenState = { _ in .closed },
        onChoose: @escaping (Workspace, WorktreeOrigin?) -> Void,
        onSwitch: @escaping (WorkspaceID) -> Void = { _ in },
        onReveal: @escaping (Int, WorkspaceID) -> Bool = { _, _ in false },
        onAddWorkspace: @escaping () -> Void,
        onNewWorkspace: @escaping (String?) -> Void = { _ in },
        onActivateHost: @escaping (SSHHostID) -> Void = { _ in },
        machines: [String] = [],
        loadMachineWorkspaces: (String, @escaping ([Workspace]) -> Void) -> Void = { _, _ in },
        onOpenOnMachine: @escaping (String, Workspace?) -> Void = { _, _ in },
        onDismiss: @escaping () -> Void
    ) {
        self.entries = entries
        self.hosts = hosts
        self.currentHost = currentHost
        self.hostOpenState = hostOpenState
        self.open = open
        self.elsewhere = elsewhere
        self.current = current
        self.removals = removals
        self.configuredPaths = Set(entries.map { $0.path.standardizedFileURL })
        self.churnProbed = []
        for path in configuredPaths { listings[path] = GitRepoStatus.worktrees(path, on: .thisMac) }
        self.worktreeOwners = WorkspacePickerList.owners(among: entries, listings: listings)
        self.rows = WorkspacePickerList.list(
            WorkspacePickerList.groups(
                open: open, elsewhere: elsewhere, entries: entries, hosts: hosts, listings: [:], configured: [],
                owners: [:]),
            query: nil)
        self.onChoose = onChoose
        self.onSwitch = onSwitch
        self.onReveal = onReveal
        self.openState = openState
        self.onAddWorkspace = onAddWorkspace
        self.onNewWorkspace = onNewWorkspace
        self.onActivateHost = onActivateHost
        self.onOpenOnMachine = onOpenOnMachine
        machineEntries = machines.map { WorkspacePickerList.MachineEntries(machine: $0, workspaces: []) }
        super.init(
            placeholder: "Search workspaces",
            emptyText: "",
            onDismiss: onDismiss)

        let probes = configuredPaths.union(
            (open + elsewhere).filter { $0.machine == nil }.map { $0.folder.standardizedFileURL })
        churnProbed = probes.union(listings.values.flatMap { $0.worktrees.map(\.path.standardizedFileURL) })
        refreshes.append(GitRepoStatus.refresh(Array(probes), on: .thisMac) { [weak self] in self?.rebuild() })
        refreshChurn(Array(churnProbed))
        relistWorktrees()
        rebuild(animated: false)
        for machine in machines {
            loadMachineWorkspaces(machine) { [weak self] workspaces in self?.setWorkspaces(workspaces, on: machine) }
        }
    }

    func setWorkspaces(_ workspaces: [Workspace], on machine: String) {
        guard let index = machineEntries.firstIndex(where: { $0.machine == machine }) else { return }
        machineEntries[index] = WorkspacePickerList.MachineEntries(machine: machine, workspaces: workspaces)
        rebuild()
    }

    // Another machine's workspace is open where a running one on that machine sits at its folder.
    private func running(_ workspace: Workspace, on machine: String) -> (WorkspacePickerList.State, RunningWorkspace)? {
        let folder = workspace.path.standardizedFileURL.path
        let matches = { (row: RunningWorkspace) in
            row.id != nil && row.isConfigured && row.machine == machine && row.folder.standardizedFileURL.path == folder
        }
        if let here = open.first(where: matches) { return (here.id == current ? .current : .open, here) }
        return elsewhere.first(where: matches).map { (.otherWindow, $0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func relistWorktrees() {
        worktreeRefresh?.cancel()
        worktreeRefresh = GitRepoStatus.refreshWorktrees(entries.map(\.path), on: .thisMac) {
            [weak self] path, listing in
            self?.setWorktrees(listing, for: path)
        }
    }

    // Removal waits for the dismiss animation, so the probes stop when dismissal starts.
    override func animateOut(completion: @escaping () -> Void) {
        stopRefreshing()
        super.animateOut(completion: completion)
    }

    // A closing window keeps its modal in place, so the picker stops on the close itself.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowCloseObserver.map(NotificationCenter.default.removeObserver)
        windowCloseObserver = window.map {
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: $0, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.stopRefreshing() }
            }
        }
    }

    isolated deinit {
        windowCloseObserver.map(NotificationCenter.default.removeObserver)
        stopRefreshing()
    }

    private func stopRefreshing() {
        for token in refreshes { token.cancel() }
        worktreeRefresh?.cancel()
    }

    #if DEBUG
        var isProbingForTesting: Bool {
            !(refreshes + [worktreeRefresh].compactMap { $0 }).allSatisfy(\.isSettledForTesting)
        }
    #endif

    private func refreshChurn(_ paths: [URL]) {
        guard !paths.isEmpty else { return }
        refreshes.append(
            GitRepoStatus.refreshChurn(paths, on: .thisMac) { [weak self] in self?.applyGitStatus() })
    }

    private func applyGitStatus() {
        for row in rowViews { (row as? WorkspacePickerRowView)?.applyGitStatus() }
    }

    // Placement reads `GitRepoStatus.repoRoot`, which arrives off-main, so a late probe re-places rows.
    private func rebuild(animated: Bool = true) {
        let heldIndex = selected
        let held = rows.indices.contains(heldIndex) ? rowIdentity(at: heldIndex) : nil
        applyFilter(query: currentQuery)
        if rows.indices.map(rowIdentity) != laidOutIdentities { refreshRows(animated: animated) }
        reselect(byIdentity: held, near: heldIndex)
        applyGitStatus()
    }

    func setWorktrees(_ listing: WorktreeListing, for workspacePath: URL) {
        listings[workspacePath.standardizedFileURL] = listing
        let unprobed = listing.worktrees.map(\.path.standardizedFileURL).filter {
            churnProbed.insert($0).inserted
        }
        refreshChurn(unprobed)
        worktreeOwners = WorkspacePickerList.owners(among: entries, listings: listings)
        rebuild()
    }

    // An open worktree keeps no `Worktree` of its own, so its row resolves back through the listings.
    private func listedWorktree(at folder: URL) -> (worktree: Worktree, parent: Workspace)? {
        let target = folder.standardizedFileURL
        for workspace in entries {
            guard let listing = listings[workspace.path.standardizedFileURL] else { continue }
            for worktree in listing.worktrees {
                if worktree.path.standardizedFileURL == target { return (worktree, workspace) }
                if WorkspacePickerList.mirror(of: workspace, in: worktree) == target { return (worktree, workspace) }
            }
        }
        return nil
    }

    override func numberOfRows() -> Int { rows.count }

    // New Workspace holds the selection until a query matches something, so a search that finds nothing makes one.
    override func defaultSelectionIndex() -> Int {
        let selectable = rows.indices.filter { isSelectable(at: $0) }
        guard let query = newWorkspaceName else {
            let notCurrent = selectable.filter { state(at: $0) != .current }
            return notCurrent.first { state(at: $0) != nil } ?? notCurrent.first ?? selectable.first ?? 0
        }
        if let exact = selectable.first(where: { WorkspacePickerList.isNamed(rows[$0], query) }) { return exact }
        let best = selectable.compactMap { index in WorkspacePickerList.score(rows[index], query).map { (index, $0) } }
            .max { $0.1 < $1.1 }
        return best?.0 ?? selectable.first ?? 0
    }

    private func state(at index: Int) -> WorkspacePickerList.State? {
        switch rows[index] {
        case .open(let running): return running.id == current ? .current : .open
        case .elsewhere: return .otherWindow
        case .worktree(let worktree, let parent):
            switch WorkspacePickerList.worktreeOpenState(worktree, parent: parent, openState: openState) {
            case .here: return .open
            case .elsewhere: return .otherWindow
            case .closed: return nil
            }
        case .host(let host):
            if host == currentHost { return .current }
            switch hostOpenState(host) {
            case .here: return .open
            case .elsewhere: return .otherWindow
            case .closed: return nil
            }
        case .machineWorkspace(let workspace, let machine): return running(workspace, on: machine)?.0
        case .machineOpen(let running, let isHere):
            return isHere ? (running.id == current ? .current : .open) : .otherWindow
        default: return nil
        }
    }

    var newWorkspaceName: String? { newWorkspaceName(currentQuery) }

    private func newWorkspaceName(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    override func makeRow(at index: Int) -> PaletteRowView {
        switch rows[index] {
        case .newWorkspace:
            return WorkspacePickerActionRowView(
                icon: .newWorkspace, title: newWorkspaceName.map { "New Workspace “\($0)”" } ?? "New Workspace",
                shortcut: Chord.displayed(.newWorkspace, in: GeneralConfig.current.keymap)?.displayGlyph,
                emphasis: .listed)
        case .add:
            return WorkspacePickerActionRowView(icon: .addWorkspace, title: "Add Workspace…", shortcut: nil)
        case .open(let workspace), .elsewhere(let workspace):
            if let removing = removingWorktree(workspace) { return WorkspacePickerRemovingRowView(worktree: removing) }
            return WorkspacePickerRowView(open: workspace, state: state(at: index))
        case .closedParent(let running, let entry):
            return entry.map { WorkspacePickerRowView(workspace: $0) } ?? WorkspacePickerRowView(ghost: running)
        case .workspace(let workspace):
            return WorkspacePickerRowView(workspace: workspace)
        case .worktree(let worktree, let parent):
            guard !removals.isRemoving(worktree.path) else { return WorkspacePickerRemovingRowView(worktree: worktree) }
            return WorkspacePickerRowView(worktree: worktree, parent: parent, state: state(at: index))
        case .host(let host):
            return WorkspacePickerHostRowView(
                host: host, status: SSHHostStatusCenter.shared.status(of: host), state: state(at: index))
        case .newOnMachine(let machine):
            return WorkspacePickerActionRowView(
                icon: .newWorkspace, title: MachineWorkspaces.newTitle(on: machine), shortcut: nil)
        case .machineWorkspace(let workspace, _):
            return WorkspacePickerRowView(machineWorkspace: workspace, state: state(at: index))
        case .machineOpen(let running, _):
            return WorkspacePickerRowView(machineOpen: running, state: state(at: index))
        }
    }

    private func openState(row: WorkspacePickerList.Row) -> WorkspaceOpenState {
        switch row {
        case .newWorkspace, .add, .closedParent, .host, .newOnMachine: return .closed
        case .machineOpen(_, let isHere): return isHere ? .here : .elsewhere
        case .machineWorkspace(let workspace, let machine):
            switch running(workspace, on: machine)?.0 {
            case .current?, .open?: return .here
            case .otherWindow?: return .elsewhere
            case nil: return .closed
            }
        case .open: return .here
        case .elsewhere: return .elsewhere
        case .workspace(let workspace): return openState(workspace.path)
        case .worktree(let worktree, let parent):
            return WorkspacePickerList.worktreeOpenState(worktree, parent: parent, openState: openState)
        }
    }

    override func isSelectable(at index: Int) -> Bool {
        switch rows[index] {
        case .closedParent(_, let entry): return entry != nil
        case .open(let workspace), .elsewhere(let workspace): return removingWorktree(workspace) == nil
        case .worktree(let worktree, _): return !removals.isRemoving(worktree.path)
        case .newWorkspace, .add, .workspace, .host, .newOnMachine, .machineWorkspace, .machineOpen: return true
        }
    }

    func presentConfirm(_ card: ConfirmCard) { confirm.present(card) }

    override func focusInitialResponder() {
        if let card = confirm.card { card.focusInitialResponder() } else { focusQuery() }
    }

    func dismissConfirm() {
        confirm.dismiss { [weak self] in self?.focusQuery() }
    }

    #if DEBUG
        var presentedConfirmForTesting: ConfirmCard? { confirm.card }
    #endif

    func refreshOpen(_ running: [RunningWorkspace], elsewhere others: [RunningWorkspace], current: WorkspaceID?) {
        open = running
        elsewhere = others
        self.current = current
        rebuild()
    }

    func dropWorktree(at path: URL, open running: [RunningWorkspace]) {
        open = running
        elsewhere = WorkspacePickerList.droppingOrphanedGhosts(
            elsewhere.filter { $0.machine != nil || !GitRepo.isInside($0.folder, path) })
        let target = path.standardizedFileURL
        for (workspace, listing) in listings {
            listings[workspace] = WorktreeListing(
                commonDir: listing.commonDir,
                worktrees: listing.worktrees.filter { $0.path.standardizedFileURL != target })
        }
        worktreeOwners = WorkspacePickerList.owners(among: entries, listings: listings)
        refreshRemovalState()
    }

    func refreshRemovalState() { rebuild() }

    // In place, so a probe flipping a host's reachability never replays its row's arrival.
    func refreshHostStatuses() {
        let hostRows = rowViews.compactMap { $0 as? WorkspacePickerHostRowView }
        for row in hostRows { row.setStatus(SSHHostStatusCenter.shared.status(of: row.host)) }
        let restated = rows.indices.contains { index in
            guard case .host(let host) = rows[index] else { return false }
            return hostRows.first { $0.host == host }?.state != state(at: index)
        }
        if restated { rebuild(animated: false) }
    }

    private func removingWorktree(_ running: RunningWorkspace) -> Worktree? {
        guard running.isWorktree, let found = listedWorktree(at: running.folder),
            removals.isRemoving(found.worktree.path)
        else { return nil }
        return found.worktree
    }

    override func rowIdentity(at index: Int) -> AnyHashable? {
        switch rows[index] {
        case .newWorkspace: return ["new", newWorkspaceName ?? ""]
        case .add: return ["add"]
        case .closedParent(let running, let entry):
            return ["parent", "\(running.window)", running.folder.path, entry?.title ?? ""]
        case .open(let workspace):
            return [
                "open", "\(workspace.window)", "\(workspace.id?.raw ?? -1)", workspace.folder.path, workspace.name,
                removingWorktree(workspace) == nil ? "" : "removing", workspace.removedWorktreeName ?? "",
                state(at: index)?.rawValue ?? "",
            ]
        case .elsewhere(let workspace):
            return [
                "elsewhere", "\(workspace.window)", "\(workspace.id?.raw ?? -1)", workspace.folder.path, workspace.name,
                removingWorktree(workspace) == nil ? "" : "removing", workspace.removedWorktreeName ?? "",
            ]
        case .workspace(let workspace): return ["workspace", workspace.title]
        case .worktree(let worktree, _):
            return [
                "worktree", worktree.path.path, removals.isRemoving(worktree.path) ? "removing" : "",
                state(at: index)?.rawValue ?? "",
            ]
        case .host(let host):
            return [
                "host", host.alias, GeneralConfig.current.displayName(of: host), state(at: index)?.rawValue ?? "",
            ]
        case .newOnMachine(let machine): return ["new on", machine]
        case .machineWorkspace(let workspace, let machine):
            return ["machine workspace", machine, workspace.title, state(at: index)?.rawValue ?? ""]
        case .machineOpen(let running, _):
            return [
                "machine open", "\(running.window)", "\(running.id?.raw ?? -1)", running.name,
                state(at: index)?.rawValue ?? "",
            ]
        }
    }

    override func applyFilter(query: String) {
        let groups = WorkspacePickerList.groups(
            open: open, elsewhere: elsewhere, entries: entries, hosts: hosts, listings: listings,
            configured: configuredPaths, owners: worktreeOwners, machines: machineEntries)
        rows = WorkspacePickerList.list(groups, query: newWorkspaceName(query))
    }

    override func returnAction(at index: Int) -> String? {
        switch rows[index] {
        case .newWorkspace, .newOnMachine: return "New Workspace"
        case .add: return "Add Workspace"
        case .host(let host): return host == currentHost || hostOpenState(host) != .closed ? "Switch" : "Open"
        default: break
        }
        return openState(row: rows[index]) == .closed ? "Open" : "Switch"
    }

    override func shortcutHints(at index: Int) -> [HintFooter.Hint] {
        let keymap = GeneralConfig.current.keymap
        var hints: [HintFooter.Hint] = []
        if let chord = Chord.displayed(.newWorkspace, in: keymap) {
            hints.append(HintFooter.Hint(keys: chord.displayGlyph, label: Self.newHintLabel))
        }
        if createTarget != nil, let chord = Chord.displayed(.createWorktree, in: keymap) {
            hints.append(HintFooter.Hint(keys: chord.displayGlyph, label: "New Worktree"))
        }
        if let chord = Chord.displayed(.removeWorktree, in: keymap) {
            if selectedWorktree != nil {
                hints.append(HintFooter.Hint(keys: chord.displayGlyph, label: "Remove Worktree"))
            }
            if selectedRemovedWorkspace != nil {
                hints.append(HintFooter.Hint(keys: chord.displayGlyph, label: "Close Workspace"))
            }
        }
        return hints
    }

    struct CreateTarget: Equatable {
        let workspace: Workspace
        let repo: URL
    }

    var createTarget: CreateTarget? {
        guard rows.indices.contains(selected) else { return nil }
        switch rows[selected] {
        case .newWorkspace, .add, .host, .newOnMachine, .machineWorkspace, .machineOpen: return nil
        case .closedParent(_, let entry): return entry.map { CreateTarget(workspace: $0, repo: $0.path) }
        case .open(let row), .elsewhere(let row):
            if row.isWorktree {
                guard let found = listedWorktree(at: row.folder) else { return nil }
                return CreateTarget(workspace: found.parent, repo: found.worktree.path)
            }
            guard let entry = entries.first(where: { $0.path.standardizedFileURL == row.folder.standardizedFileURL })
            else { return nil }
            return CreateTarget(workspace: entry, repo: entry.path)
        case .workspace(let workspace):
            return CreateTarget(workspace: workspace, repo: workspace.path)
        case .worktree(let worktree, let parent):
            return CreateTarget(workspace: parent, repo: worktree.path)
        }
    }

    var selectedWorktree: (worktree: Worktree, parent: Workspace)? {
        guard rows.indices.contains(selected) else { return nil }
        switch rows[selected] {
        case .worktree(let worktree, let parent): return (worktree, parent)
        case .open(let row), .elsewhere(let row):
            guard row.isWorktree, row.removedWorktreeName == nil else { return nil }
            return listedWorktree(at: row.folder)
        default: return nil
        }
    }

    var selectedRemovedWorkspace: RunningWorkspace? {
        guard rows.indices.contains(selected) else { return nil }
        switch rows[selected] {
        case .open(let row), .elsewhere(let row): return row.removedWorktreeName == nil ? nil : row
        default: return nil
        }
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index) else { return }
        switch rows[index] {
        case .newWorkspace: onNewWorkspace(newWorkspaceName)
        case .add: onAddWorkspace()
        case .closedParent(_, let entry): if let entry { onChoose(entry, nil) }
        case .open(let row):
            guard let id = row.id else { return }
            onSwitch(id)
        case .elsewhere(let row):
            guard let id = row.id else { return }
            if onReveal(row.window, id) { return }
            if let entry = entries.first(where: {
                $0.path.standardizedFileURL == row.folder.standardizedFileURL
            }) {
                onChoose(entry, nil)
                return
            }
            Log.info("workspace reveal found no window holding it", category: .workspace)
            elsewhere.removeAll { $0.window == row.window && $0.id == row.id }
            rebuild()
        case .workspace(let workspace): onChoose(workspace, nil)
        case .host(let host): onActivateHost(host)
        case .newOnMachine(let machine): onOpenOnMachine(machine, nil)
        case .machineWorkspace(let workspace, let machine):
            switch running(workspace, on: machine) {
            case (.otherWindow, let row)?: if let id = row.id, onReveal(row.window, id) { return }
            case (_, let row)?: if let id = row.id { return onSwitch(id) }
            case nil: break
            }
            onOpenOnMachine(machine, workspace)
        case .machineOpen(let running, let isHere):
            guard let id = running.id else { return }
            if isHere { return onSwitch(id) }
            if onReveal(running.window, id) { return }
            elsewhere.removeAll { $0.window == running.window && $0.id == id }
            rebuild()
        case .worktree(let worktree, let parent):
            onChoose(
                Self.workspace(
                    for: worktree, parent: parent, repoRoot: GitRepoStatus.repoRoot(parent.path, on: .thisMac)),
                WorktreeOrigin(parent: parent, worktree: worktree))
        }
    }

    /// A worktree is cut at the repo root, so a parent pointing into the repo opens at its own folder inside it.
    nonisolated static func workspace(for worktree: Worktree, parent: Workspace, repoRoot: URL?) -> Workspace {
        Workspace(
            title: "\(parent.title): \(worktree.name)",
            path: GitRepo.mirrored(parent.path, from: repoRoot, into: worktree.path)
                ?? worktree.path.standardizedFileURL,
            tabs: parent.tabs, focus: parent.focus, env: parent.env, carry: parent.carry)
    }
}
