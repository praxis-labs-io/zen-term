import AppKit
import AppLog
import TerminalKit
import WorktreeKit
import ZenTermCore

final class RepoPickerOverlay: PaletteOverlay {
    private let onChoose: (Workspace, WorktreeOrigin?) -> Void
    private let onSwitch: (WorkspaceID) -> Void
    private let onReveal: (Int, WorkspaceID) -> Bool
    private let openState: (URL) -> WorkspaceOpenState
    private let onAddWorkspace: () -> Void
    private let onNewWorkspace: (String?) -> Void
    private let onOpenOnMachine: (String?, Workspace?) -> Void
    private let onCreateWorktree: () -> Void
    private let onRemoveWorktree: () -> Void
    private let onEdit: (Workspace) -> Void
    private let onRename: (WorkspaceID) -> Void
    private let onClose: (WorkspaceID) -> Void
    private var machineEntries: [WorkspacePickerList.MachineEntries]
    // By the name each row shows, so a rename while the picker is open still opens on the machine the row named.
    private let machineIDs: [String: String]

    private let entries: [Workspace]
    private var open: [RunningWorkspace]
    private var elsewhere: [RunningWorkspace]
    private var current: WorkspaceID?
    private var sample: OpenWorkspaces?
    private let worktrees: WorkspacePickerWorktrees

    /// Cancelled per picker, not queue-wide: another window's picker shares the queue.
    private var refreshes: [GitRepoStatus.RefreshToken] = []
    private(set) var churnProbed: Set<URL>
    private let configuredPaths: Set<URL>
    private var lines: [WorkspacePickerList.Line] = []
    private var folds = WorkspacePickerFolds()
    // The row a reload keeps selected, so the list never scrolls to its default row on the way.
    private var heldRow: AnyHashable?
    private let removals: WorktreeRemovalTracker

    init(
        entries: [Workspace], open: [RunningWorkspace] = [], elsewhere: [RunningWorkspace] = [],
        current: WorkspaceID? = nil,
        removals: WorktreeRemovalTracker = WorktreeRemovalTracker(), readsGit: Bool = true,
        openState: @escaping (URL) -> WorkspaceOpenState = { _ in .closed },
        onChoose: @escaping (Workspace, WorktreeOrigin?) -> Void,
        onSwitch: @escaping (WorkspaceID) -> Void = { _ in },
        onReveal: @escaping (Int, WorkspaceID) -> Bool = { _, _ in false },
        onAddWorkspace: @escaping () -> Void,
        onNewWorkspace: @escaping (String?) -> Void = { _ in },
        machines: [TerminalKit.Machine] = [], newerLayout: Set<String> = [],
        loadMachineWorkspaces: (String, @escaping ([Workspace]) -> Void) -> Void = { _, _ in },
        onOpenOnMachine: @escaping (String?, Workspace?) -> Void = { _, _ in },
        onCreateWorktree: @escaping () -> Void = {}, onRemoveWorktree: @escaping () -> Void = {},
        onEdit: @escaping (Workspace) -> Void = { _ in }, onRename: @escaping (WorkspaceID) -> Void = { _ in },
        onClose: @escaping (WorkspaceID) -> Void = { _ in },
        presentsSample: Bool = false, onDismiss: @escaping () -> Void
    ) {
        self.entries = entries
        self.open = open
        self.elsewhere = elsewhere
        self.current = current
        self.removals = removals
        self.configuredPaths = Set(entries.map { $0.path.standardizedFileURL })
        self.churnProbed = []
        self.worktrees = WorkspacePickerWorktrees(entries: entries)
        self.onChoose = onChoose
        self.onSwitch = onSwitch
        self.onReveal = onReveal
        self.openState = openState
        self.onAddWorkspace = onAddWorkspace
        self.onNewWorkspace = onNewWorkspace
        self.onOpenOnMachine = onOpenOnMachine
        self.onCreateWorktree = onCreateWorktree
        self.onRemoveWorktree = onRemoveWorktree
        self.onEdit = onEdit
        self.onRename = onRename
        self.onClose = onClose
        #if DEBUG
            let machines = machines + SidebarFakeMachines.machines(besides: machines)
        #endif
        machineEntries = machines.map {
            WorkspacePickerList.MachineEntries(
                machine: $0.name,
                opensWorkspaces: MachineWorkspaces.opensWorkspaces($0, newerLayout: newerLayout))
        }
        machineIDs = Dictionary(machines.map { ($0.name, $0.id) }) { first, _ in first }
        #if DEBUG
            for index in machineEntries.indices {
                guard let id = machineIDs[machineEntries[index].machine] else { continue }
                machineEntries[index].workspaces = SidebarFakeMachines.workspaces(on: id) ?? []
            }
        #endif
        super.init(
            placeholder: "Search workspaces",
            emptyText: "",
            presentsSample: presentsSample, onDismiss: onDismiss)

        let running = readsGit ? (open + elsewhere).filter { $0.machine == nil } : []
        let probes = configuredPaths.union(running.map { $0.folder.standardizedFileURL })
        churnProbed = probes.union(worktrees.listings.values.flatMap { $0.worktrees.map(\.path.standardizedFileURL) })
        refreshes.append(GitRepoStatus.refresh(Array(probes), on: .thisMac) { [weak self] in self?.rebuild() })
        refreshChurn(Array(churnProbed))
        worktrees.onAnswer = { [weak self] in self?.setWorktrees($1, for: $0) }
        relistWorktrees()
        applyFilter(query: "")
        refreshRows()
        for machine in machineEntries.filter(\.opensWorkspaces).map(\.machine) {
            #if DEBUG
                if SidebarFakeMachines.isFake(machine: machineIDs[machine]) { continue }
            #endif
            loadMachineWorkspaces(machine) { [weak self] workspaces in self?.setWorkspaces(workspaces, on: machine) }
        }
    }

    private func openOnMachine(_ machine: String?, _ workspace: Workspace?) {
        guard let machine else { return onOpenOnMachine(nil, workspace) }
        #if DEBUG
            if SidebarFakeMachines.isFake(machine: machineIDs[machine]) { return }
        #endif
        onOpenOnMachine(machineIDs[machine] ?? machine, workspace)
    }

    func setWorkspaces(_ workspaces: [Workspace], on machine: String) {
        guard let index = machineEntries.firstIndex(where: { $0.machine == machine }) else { return }
        machineEntries[index].workspaces = workspaces
        rebuild()
    }

    private var machineInFocus: String? { open.first { $0.id == current }?.machine }

    private func isNewRow(at index: Int) -> Bool {
        lines.indices.contains(index) && lines[index].row.isNew
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func relistWorktrees() { worktrees.readAll() }

    // Removal waits for the dismiss animation, so the probes stop when dismissal starts.
    override func animateOut(completion: @escaping () -> Void) {
        stopRefreshing()
        super.animateOut(completion: completion)
    }

    override func windowWillTearDown() { stopRefreshing() }

    isolated deinit { stopRefreshing() }

    private func stopRefreshing() {
        for token in refreshes { token.cancel() }
        worktrees.stop()
    }

    // Git's status read can fail in the same outage, and a worktree opens where the repo root says.
    private func retry(_ workspace: URL) {
        worktrees.retry(workspace)
        refreshes.append(
            GitRepoStatus.refresh([workspace], on: .thisMac, isRetry: true) { [weak self] in self?.rebuild() })
        refreshChurn([workspace])
        rebuild()
    }

    private func refreshChurn(_ paths: [URL]) {
        guard !paths.isEmpty else { return }
        refreshes.append(
            GitRepoStatus.refreshChurn(paths, on: .thisMac) { [weak self] in self?.applyGitStatus() })
    }

    private func applyGitStatus() {
        for row in rowViews { (row as? WorkspacePickerRowView)?.applyGitStatus() }
    }

    // Placement reads `GitRepoStatus.repoRoot`, which arrives off-main, so a late probe re-places rows.
    // Until the user moves it, the selection follows a query's best match.
    private func rebuild() {
        let heldIndex = selected
        let isDefault = selectionIsDefault
        let follows = isDefault && newWorkspaceName != nil
        reload(holding: follows ? nil : rowIdentity(at: heldIndex), near: heldIndex)
        selectionIsDefault = isDefault
        applyGitStatus()
    }

    // Until the user searches or moves the selection, a reload leaves the list where it is scrolled.
    private func reload(holding row: AnyHashable?, near index: Int) {
        let unread = lines.indices.contains(index) ? lines[index].row.unreadWorkspace : nil
        let lead = lines.firstIndex { unread != nil && $0.fold?.workspace == unread }.flatMap(rowIdentity)
        applyFilter(query: currentQuery)
        var held = row
        if let unread, !lines.indices.contains(where: { rowIdentity(at: $0) == row }) {
            let closed = lines.firstIndex { $0.row.isClosedWorktree && $0.fold?.workspace == unread }
            held = closed.flatMap(rowIdentity) ?? lead
        }
        heldRow = held
        defer { heldRow = nil }
        let changesRows = lines.indices.map(rowIdentity) != laidOutIdentities
        let scrolls = newWorkspaceName != nil || !selectionIsDefault
        if changesRows {
            refreshRows(animated: true, scrolls: scrolls)
        } else {
            for (index, row) in rowViews.enumerated() { updateRow(row, at: index) }
        }
        let next = held ?? rowIdentity(at: defaultSelectionIndex())
        reselect(byIdentity: next, near: index, scrolls: scrolls && (changesRows || rowIdentity(at: selected) != next))
    }

    // Takes Tab on every row, so it never moves the keyboard out of the search field.
    override func toggleFold(at index: Int) -> Bool {
        closeActionsMenu()
        guard !KeyboardFocus.isKeyRepeating, let fold = toggleableFold(at: index),
            let lead = lines.firstIndex(where: { $0.fold?.workspace == fold.workspace })
        else { return true }
        holdingScroll {
            let workspace = rowIdentity(at: lead)
            folds.toggle(fold)
            reload(holding: workspace, near: lead)
            selectionIsDefault = false
            return rows(of: fold.workspace) ?? lead...lead
        }
        return true
    }

    private func rows(of workspace: URL) -> ClosedRange<Int>? {
        let rows = lines.indices.filter { lines[$0].fold?.workspace == workspace }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first...(lines[first].fold?.isUnfolded == true ? last : first)
    }

    // An open worktree stays listed while its group is folded, so there it has nothing to hide.
    private func toggleableFold(at index: Int) -> WorkspacePickerList.Fold? {
        guard lines.indices.contains(index), let fold = lines[index].fold else { return nil }
        return fold.isUnfolded || leadsFold(at: index) ? fold : nil
    }

    private func leadsFold(at index: Int) -> Bool {
        guard let fold = lines[index].fold else { return false }
        return index == 0 || lines[index - 1].fold?.workspace != fold.workspace
    }

    func setWorktrees(_ listing: WorktreeListing, for workspacePath: URL) {
        setWorktrees(.success(listing), for: workspacePath)
    }

    private func setWorktrees(_ answer: Result<WorktreeListing, Error>, for workspacePath: URL) {
        worktrees.record(answer, for: workspacePath.standardizedFileURL)
        if case .success(let listing) = answer {
            refreshChurn(listing.worktrees.map(\.path.standardizedFileURL).filter { churnProbed.insert($0).inserted })
        }
        rebuild()
    }

    override func numberOfRows() -> Int { lines.count }

    override func defaultSelectionIndex() -> Int {
        if let heldRow,
            let index = lines.indices.first(where: { rowIdentity(at: $0) == heldRow && isSelectable(at: $0) })
        {
            return index
        }
        let selectable = lines.indices.filter { isSelectable(at: $0) }
        let workspaces = selectable.filter { !isNewRow(at: $0) && lines[$0].row.unreadWorkspace == nil }
        return newWorkspaceName.map { bestMatch($0, among: workspaces) } ?? selectable.first ?? 0
    }

    // A listed workspace no name matched is there for its machine's name. Add Workspace… fuzzily matches too many names
    // a person might give a new workspace, so it holds the selection only while the query spells it.
    private func bestMatch(_ query: String, among workspaces: [Int]) -> Int {
        let branch = { WorkspacePickerRowView.branch(of: $0) }
        if let exact = workspaces.first(where: {
            WorkspacePickerList.isNamed(lines[$0].row, query, branch: branch)
        }) {
            return exact
        }
        let scored = workspaces.compactMap { index in
            WorkspacePickerList.score(lines[index].row, query, branch: branch).map { (index: index, score: $0) }
        }
        if let match = scored.max(by: { $0.score < $1.score })?.index ?? workspaces.first { return match }
        let add = lines.firstIndex { if case .add = $0.row { true } else { false } }
        return add.flatMap { WorkspacePickerList.isSpelling(lines[$0].row, query) ? $0 : nil } ?? 0
    }

    private func state(at index: Int) -> WorkspacePickerList.State? {
        switch lines[index].row {
        case .open(let running): return running.id == current ? .current : .open
        case .elsewhere: return .otherWindow
        case .worktree(let worktree, let parent):
            switch WorkspacePickerList.worktreeOpenState(worktree, parent: parent, openState: openState) {
            case .here: return .open
            case .elsewhere: return .otherWindow
            case .closed: return nil
            }
        default: return nil
        }
    }

    var newWorkspaceName: String? { newWorkspaceName(currentQuery) }

    private func newWorkspaceName(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    override func makeRow(at index: Int) -> PaletteRowView {
        switch lines[index].row {
        case .header(let title): return PaletteSectionHeader(title: title)
        case .newWorkspace:
            return newRow(newWorkspaceName.map { "New Workspace “\($0)”" } ?? "New Workspace", showsShortcut: true)
        case .newOnMachine(let machine):
            return newRow(MachineWorkspaces.newTitle(on: machine), showsShortcut: machine == machineInFocus)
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
        case .unreadWorktrees(_, let name, let read): return WorkspacePickerUnreadRowView(name: name, read: read)
        case .machineWorkspace(let workspace, _):
            return WorkspacePickerRowView(machineWorkspace: workspace)
        }
    }

    // The shortcut makes a workspace on the machine in focus, so only that machine's row carries it.
    private func newRow(_ title: String, showsShortcut: Bool) -> WorkspacePickerActionRowView {
        let chord = showsShortcut ? GeneralConfig.current.keymap.chords(of: .command(.newWorkspace)).first : nil
        return WorkspacePickerActionRowView(
            icon: .newWorkspace, title: title, shortcut: chord?.displayGlyph, emphasis: .listed)
    }

    override func updateRow(_ row: PaletteRowView, at index: Int) {
        if case .unreadWorktrees(_, let name, let read) = lines[index].row {
            (row as? WorkspacePickerUnreadRowView)?.show(read, name: name)
        }
        guard let row = row as? WorkspacePickerRowView else { return }
        row.isContext = lines[index].isContext
        row.read = lines[index].read
        row.fold = leadsFold(at: index) ? lines[index].fold : nil
        row.onToggleFold = { [weak self] in self?.clickRow { _ = $0.toggleFold(at: index) } }
    }

    private func openState(row: WorkspacePickerList.Row) -> WorkspaceOpenState {
        switch row {
        case .header, .newWorkspace, .add, .closedParent, .newOnMachine, .machineWorkspace, .unreadWorktrees:
            return .closed
        case .open: return .here
        case .elsewhere: return .elsewhere
        case .workspace(let workspace): return openState(workspace.path)
        case .worktree(let worktree, let parent):
            return WorkspacePickerList.worktreeOpenState(worktree, parent: parent, openState: openState)
        }
    }

    override func isSelectable(at index: Int) -> Bool {
        switch lines[index].row {
        case .header: return false
        case .closedParent(_, let entry): return entry != nil
        case .open(let workspace), .elsewhere(let workspace): return removingWorktree(workspace) == nil
        case .worktree(let worktree, _): return !removals.isRemoving(worktree.path)
        case .newWorkspace, .add, .workspace, .newOnMachine, .machineWorkspace, .unreadWorktrees: return true
        }
    }

    func refreshOpen(_ running: [RunningWorkspace], elsewhere others: [RunningWorkspace], current: WorkspaceID?) {
        open = running
        elsewhere = others
        self.current = current
        rebuild()
    }

    @discardableResult
    func refreshSample(_ listing: OpenWorkspaces) -> Bool {
        guard presentsSample, sample != listing else { return false }
        sample = listing
        machineEntries = listing.closedElsewhere
        refreshOpen(listing.open, elsewhere: [], current: listing.current)
        return true
    }

    func dropWorktree(at path: URL, open running: [RunningWorkspace]) {
        open = running
        elsewhere = WorkspacePickerList.droppingOrphanedGhosts(
            elsewhere.filter { $0.machine != nil || !GitRepo.isInside($0.folder, path) })
        worktrees.drop(path.standardizedFileURL)
        refreshRemovalState()
    }

    func refreshRemovalState() { rebuild() }

    private func removingWorktree(_ running: RunningWorkspace) -> Worktree? {
        guard running.isWorktree, let found = worktrees.worktree(of: running),
            removals.isRemoving(found.worktree.path)
        else { return nil }
        return found.worktree
    }

    override func rowIdentity(at index: Int) -> AnyHashable? {
        switch lines[index].row {
        case .header(let title): return ["header", title]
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
                "worktree", worktree.path.path, worktree.branch ?? "", worktree.name,
                removals.isRemoving(worktree.path) ? "removing" : "",
                state(at: index)?.rawValue ?? "",
            ]
        case .newOnMachine(let machine): return ["new on", machine ?? "", machine == machineInFocus ? "in focus" : ""]
        case .unreadWorktrees(let workspace, _, _): return ["unread", workspace.path.standardizedFileURL.path]
        case .machineWorkspace(let workspace, let machine):
            return ["machine workspace", machine, workspace.title]
        }
    }

    override func applyFilter(query: String) {
        let machines = WorkspacePickerList.machines(
            open: open, elsewhere: elsewhere, entries: sample?.closedHere ?? entries, listings: worktrees.listings,
            configured: configuredPaths, owners: worktrees.owners, reads: worktrees.reads, machines: machineEntries)
        let name = newWorkspaceName(query)
        folds.follow(query: name)
        lines = WorkspacePickerList.list(
            machines, query: name, folds: folds, branch: { WorkspacePickerRowView.branch(of: $0) })
    }

    override func returnAction(at index: Int) -> String? {
        switch lines[index].row {
        case .newWorkspace, .newOnMachine: return "New Workspace"
        case .add: return "Add Workspace"
        case .unreadWorktrees(_, _, let read): return read == .retrying ? nil : "Retry"
        default: break
        }
        return openState(row: lines[index].row) == .closed ? "Open" : "Switch"
    }

    override func shortcutHints(at index: Int) -> [HintFooter.Hint] {
        toggleableFold(at: index).map { [HintFooter.Hint(keys: RowMenu.tabKey, label: $0.actionTitle)] } ?? []
    }

    override var offersActions: Bool { true }

    override func menuTitle(at index: Int) -> String? { (rowViews[index] as? ListRow)?.title }

    override func menuGroups(at index: Int) -> [[RowMenu.Item]] {
        guard removedWorkspace(at: index) == nil else {
            return [
                [
                    item("Close Workspace", .command(.command(.removeWorktree))) {
                        _ = $0.handle(.command(.removeWorktree))
                    }
                ]
            ]
        }
        let row = lines[index].row
        guard row.unreadWorkspace == nil else { return [] }
        var groups = [
            [
                returnAction(at: index).map { item($0, .returnKey) { $0.activateRow(at: $0.selected) } },
                (row.isWorktree ? nil : toggleableFold(at: index)).map {
                    item($0.actionTitle, .tab) { _ = $0.toggleFold(at: $0.selected) }
                },
                createTarget(at: index).map { _ in
                    item("New Worktree…", .command(.command(.createWorktree))) {
                        _ = $0.handle(.command(.createWorktree))
                    }
                },
            ].compactMap { $0 }
        ]
        if removableWorktree(at: index) != nil {
            let shortcut = RowMenu.Item.Shortcut.command(.command(.removeWorktree))
            groups.append([
                item("Remove Worktree…", shortcut, isDestructive: true) { _ = $0.handle(.command(.removeWorktree)) }
            ])
        }
        var workspace =
            editableWorkspace(at: index).map { entry in
                [item("Edit Workspace…", nil) { $0.onEdit(entry) }]
            } ?? []
        if case .open(let running) = row, !running.isWorktree, let id = running.id {
            workspace += [
                item("Rename Workspace", nil) { $0.onRename(id) }, item("Close Workspace", nil) { $0.onClose(id) },
            ]
        }
        return workspace.isEmpty ? groups : groups + [workspace]
    }

    private func item(
        _ title: String, _ shortcut: RowMenu.Item.Shortcut?, isDestructive: Bool = false,
        run: @escaping (RepoPickerOverlay) -> Void
    ) -> RowMenu.Item {
        RowMenu.Item(title: title, shortcut: shortcut, isDestructive: isDestructive) { [weak self] in self.map(run) }
    }

    override func handle(_ chord: KeyAction) -> Bool {
        guard chord == .command(.createWorktree) || chord == .command(.removeWorktree) else { return false }
        closeActionsMenu()
        if chord == .command(.createWorktree) { onCreateWorktree() } else { onRemoveWorktree() }
        return true
    }

    struct CreateTarget: Equatable {
        let workspace: Workspace
        let repo: URL
    }

    // The configuration an open workspace came from, on its own machine.
    private func entry(for running: RunningWorkspace) -> Workspace? {
        let sitsHere = { (entry: Workspace) in
            entry.path.standardizedFileURL.path == running.folder.standardizedFileURL.path
        }
        guard let machine = running.machine else { return entries.first(where: sitsHere) }
        guard running.isConfigured else { return nil }
        return machineEntries.first { $0.machine == machine }?.workspaces.first(where: sitsHere)
    }

    private func editableWorkspace(at index: Int) -> Workspace? {
        switch lines[index].row {
        case .workspace(let entry): return entry
        case .closedParent(_, let entry): return entry
        case .open(let running), .elsewhere(let running):
            guard running.machine == nil, running.isConfigured, !running.isWorktree else { return nil }
            return entries.entry(at: running.folder, titled: running.name)
        default: return nil
        }
    }

    var createTarget: CreateTarget? { createTarget(at: selected) }

    private func createTarget(at index: Int) -> CreateTarget? {
        guard lines.indices.contains(index) else { return nil }
        switch lines[index].row {
        case .header, .newWorkspace, .add, .newOnMachine, .machineWorkspace: return nil
        case .closedParent(_, let entry): return entry.map { CreateTarget(workspace: $0, repo: $0.path) }
        case .open(let row), .elsewhere(let row):
            if row.isWorktree {
                guard let found = worktrees.worktree(of: row) else { return nil }
                return CreateTarget(workspace: found.parent, repo: found.worktree.path)
            }
            guard row.machine == nil else { return nil }
            return entry(for: row).map { CreateTarget(workspace: $0, repo: $0.path) }
        case .workspace(let workspace), .unreadWorktrees(let workspace, _, _):
            return CreateTarget(workspace: workspace, repo: workspace.path)
        case .worktree(let worktree, let parent):
            return CreateTarget(workspace: parent, repo: worktree.path)
        }
    }

    var selectedWorktree: (worktree: Worktree, parent: Workspace)? { removableWorktree(at: selected) }

    private func removableWorktree(at index: Int) -> (worktree: Worktree, parent: Workspace)? {
        guard lines.indices.contains(index) else { return nil }
        switch lines[index].row {
        case .worktree(let worktree, let parent): return (worktree, parent)
        case .open(let row), .elsewhere(let row):
            guard row.isWorktree, row.removedWorktreeName == nil else { return nil }
            return worktrees.worktree(of: row)
        default: return nil
        }
    }

    var selectedRemovedWorkspace: RunningWorkspace? { removedWorkspace(at: selected) }

    private func removedWorkspace(at index: Int) -> RunningWorkspace? {
        guard lines.indices.contains(index) else { return nil }
        switch lines[index].row {
        case .open(let row), .elsewhere(let row): return row.removedWorktreeName == nil ? nil : row
        default: return nil
        }
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard lines.indices.contains(index) else { return }
        switch lines[index].row {
        case .header: break
        case .newWorkspace: onNewWorkspace(newWorkspaceName)
        case .add: onAddWorkspace()
        case .closedParent(_, let entry): if let entry { onChoose(entry, nil) }
        case .open(let row):
            guard let id = row.id else { return }
            onSwitch(id)
        case .elsewhere(let row):
            guard let id = row.id else { return }
            if onReveal(row.window, id) { return }
            if let entry = entry(for: row) {
                return row.machine == nil ? onChoose(entry, nil) : openOnMachine(row.machine, entry)
            }
            Log.info("workspace reveal found no window holding it", category: .workspace)
            elsewhere.removeAll { $0.window == row.window && $0.id == row.id }
            rebuild()
        case .workspace(let workspace): onChoose(workspace, nil)
        case .unreadWorktrees(let workspace, _, let read):
            guard read != .retrying else { return }
            retry(workspace.path.standardizedFileURL)
        case .newOnMachine(let machine): openOnMachine(machine, nil)
        case .machineWorkspace(let workspace, let machine): openOnMachine(machine, workspace)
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
