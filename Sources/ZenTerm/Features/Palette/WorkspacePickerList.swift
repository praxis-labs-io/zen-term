import Foundation
import WorktreeKit

enum WorkspacePickerList {
    enum Row {
        case header(String)
        // The search row, which makes a workspace on the machine in focus.
        case newWorkspace
        // Nil is this Mac.
        case newOnMachine(String?)
        case add
        case open(RunningWorkspace)
        case elsewhere(RunningWorkspace)
        case closedParent(RunningWorkspace, entry: Workspace?)
        case workspace(Workspace)
        case worktree(Worktree, parent: Workspace)
        // Stands over a workspace's closed worktrees while git's last read of them failed. Named as its lead is.
        case unreadWorktrees(Workspace, name: String, WorkspacePickerWorktrees.Read)
        // A workspace another machine configures, with none open for it.
        case machineWorkspace(Workspace, machine: String)

        var isNew: Bool {
            switch self {
            case .newWorkspace, .newOnMachine, .add: return true
            default: return false
            }
        }

        var isClosedWorktree: Bool { if case .worktree = self { true } else { false } }

        var unreadWorkspace: URL? {
            if case .unreadWorktrees(let workspace, _, _) = self { workspace.path.standardizedFileURL } else { nil }
        }

        var isWorktree: Bool {
            switch self {
            case .worktree: return true
            case .open(let running), .elsewhere(let running): return running.isWorktree
            default: return false
            }
        }
    }

    struct Line {
        let row: Row
        // A parent a query keeps only because one of its worktrees matched.
        var isContext = false
        // On every row of a workspace that has something to fold, shown or not.
        var fold: Fold?
        // On a workspace's lead while its worktrees load, or after git failed to read them.
        var read: WorkspacePickerWorktrees.Read?
    }

    struct Fold: Equatable {
        let workspace: URL
        // Nil when a failed read is all there is to show.
        let count: Int?
        let isUnfolded: Bool

        var actionTitle: String { isUnfolded ? "Hide Worktrees" : "Show Worktrees" }
    }

    enum State: String {
        case current = "Current"
        case open = "Open"
        case otherWindow = "Other window"
    }

    enum Placement { case here, elsewhere, closed }

    struct MachineEntries {
        let machine: String
        let opensWorkspaces: Bool
        var workspaces: [Workspace] = []
    }

    struct Group {
        let placement: Placement
        var rows: [Row]
        // The configured workspace whose worktrees could not be listed yet, with why.
        var unread: Unread?
    }

    struct Unread {
        let workspace: Workspace
        let read: WorkspacePickerWorktrees.Read
    }

    struct MachineGroups {
        // Nil is this Mac.
        let machine: String?
        let opensWorkspaces: Bool
        let groups: [Group]
    }

    // Decided from config order, never the filtered list, so a query can't move a worktree to another parent.
    static func owners(
        among workspaces: [Workspace], listings: [URL: WorktreeListing]
    ) -> [URL: URL] {
        var owners: [URL: URL] = [:]
        for workspace in workspaces {
            let path = workspace.path.standardizedFileURL
            guard let listing = listings[path], !listing.worktrees.isEmpty else { continue }
            let key = listing.commonDir ?? path
            if owners[key] == nil { owners[key] = path }
        }
        return owners
    }

    // This Mac first, then the listed machines in order, then any machine only an open workspace names.
    static func machines(
        open: [RunningWorkspace], elsewhere: [RunningWorkspace], entries: [Workspace], listings: [URL: WorktreeListing],
        configured: Set<URL>, owners: [URL: URL], reads: [URL: WorkspacePickerWorktrees.Read] = [:],
        machines: [MachineEntries] = []
    ) -> [MachineGroups] {
        var machines = machines
        for name in (open + elsewhere).compactMap(\.machine) where !machines.contains(where: { $0.machine == name }) {
            machines.append(MachineEntries(machine: name, opensWorkspaces: false))
        }
        let here = MachineGroups(
            machine: nil, opensWorkspaces: true,
            groups: thisMacGroups(
                open: open.filter { $0.machine == nil }, elsewhere: elsewhere.filter { $0.machine == nil },
                entries: entries, listings: listings, configured: configured, owners: owners, reads: reads))
        return [here]
            + machines.map { entry in
                MachineGroups(
                    machine: entry.machine, opensWorkspaces: entry.opensWorkspaces,
                    groups: groups(
                        of: entry, open: open.filter { $0.machine == entry.machine },
                        elsewhere: elsewhere.filter { $0.machine == entry.machine }))
            }
    }

    // A worktree mirrors its parent's configuration, so its unopened siblings join the first group its parent leads.
    private static func thisMacGroups(
        open: [RunningWorkspace], elsewhere: [RunningWorkspace], entries: [Workspace], listings: [URL: WorktreeListing],
        configured: Set<URL>, owners: [URL: URL], reads: [URL: WorkspacePickerWorktrees.Read]
    ) -> [Group] {
        let listed = listed(open, elsewhere)
        var placed: Set<URL> = []
        func closedWorktrees(of parent: Workspace) -> [Row] {
            let path = parent.path.standardizedFileURL
            guard let listing = listings[path], owners[listing.commonDir ?? path] == path,
                placed.insert(path).inserted
            else { return [] }
            return listing.worktrees
                .filter {
                    !configured.contains($0.path.standardizedFileURL) && !isListed($0, parent: parent, among: listed)
                }
                .map { .worktree($0, parent: parent) }
        }
        var readsShown: Set<URL> = []
        func unread(_ parent: Workspace) -> Unread? {
            let path = parent.path.standardizedFileURL
            guard let read = reads[path], readsShown.insert(path).inserted else { return nil }
            return Unread(workspace: parent, read: read)
        }

        var leads: Set<URL> = listed
        let running = runningGroups(open: open, elsewhere: elsewhere) { lead in
            let folder = lead.folder.standardizedFileURL
            let parent = entries.first { $0.path.standardizedFileURL == folder }
            let opensParent = leads.insert(folder).inserted
            guard lead.id == nil else { return (nil, parent.map(closedWorktrees) ?? [], parent.flatMap(unread)) }
            return opensParent ? (parent, parent.map(closedWorktrees) ?? [], parent.flatMap(unread)) : (nil, [], nil)
        }
        return running
            + entries.filter { !leads.contains($0.path.standardizedFileURL) }.map {
                Group(placement: .closed, rows: [.workspace($0)] + closedWorktrees(of: $0), unread: unread($0))
            }
    }

    // Its folders are not on this Mac, so they compare as paths, and its closed parent only labels its worktrees.
    private static func groups(
        of entry: MachineEntries, open: [RunningWorkspace], elsewhere: [RunningWorkspace]
    ) -> [Group] {
        let titles = Dictionary(entry.workspaces.map { ($0.path.standardizedFileURL.path, $0.title) }) { first, _ in
            first
        }
        func titled(_ running: RunningWorkspace) -> RunningWorkspace {
            var running = running
            running.configuredTitle = running.isConfigured ? titles[running.folder.standardizedFileURL.path] : nil
            return running
        }
        let listed = Set((open + elsewhere).filter(\.isConfigured).map { $0.folder.standardizedFileURL.path })
        return runningGroups(open: open.map(titled), elsewhere: elsewhere.map(titled)) { _ in (nil, [], nil) }
            + entry.workspaces.filter { !listed.contains($0.path.standardizedFileURL.path) }.map {
                Group(placement: .closed, rows: [.machineWorkspace($0, machine: entry.machine)])
            }
    }

    private static func runningGroups(
        open: [RunningWorkspace], elsewhere: [RunningWorkspace],
        completing: (RunningWorkspace) -> (entry: Workspace?, worktrees: [Row], unread: Unread?)
    ) -> [Group] {
        [(open, Placement.here), (elsewhere, .elsewhere)].flatMap { running, placement in
            grouped(running).map { members in
                let lead = members[0]
                let (entry, worktrees, unread) = completing(lead)
                let first = lead.id == nil ? Row.closedParent(lead, entry: entry) : row(lead, placement)
                return Group(
                    placement: placement,
                    rows: [first] + members.dropFirst().map { row($0, placement) } + worktrees, unread: unread)
            }
        }
    }

    private static func row(_ running: RunningWorkspace, _ placement: Placement) -> Row {
        placement == .here ? .open(running) : .elsewhere(running)
    }

    private static func grouped(_ running: [RunningWorkspace]) -> [[RunningWorkspace]] {
        var groups: [[RunningWorkspace]] = []
        for row in running {
            if row.isWorktree, !groups.isEmpty {
                groups[groups.count - 1].append(row)
            } else {
                groups.append([row])
            }
        }
        return groups
    }

    static let newHeading = "New"

    static func list(
        _ machines: [MachineGroups], query: String?, folds: WorkspacePickerFolds = WorkspacePickerFolds(),
        branch: (RunningWorkspace) -> String? = { _ in nil }
    ) -> [Line] {
        let isAlone = machines.count == 1
        guard let query else {
            let machineRows =
                isAlone ? [.newWorkspace] : machines.filter(\.opensWorkspaces).map { Row.newOnMachine($0.machine) }
            let new: [Row] = [.header(newHeading)] + machineRows + [.add]
            return new.map { Line(row: $0) }
                + machines.flatMap { headed($0, $0.groups.flatMap { lines(of: $0, folds: folds) }, isAlone: isAlone) }
        }
        let new: [Row] = score(.add, query) == nil ? [.newWorkspace] : [.newWorkspace, .add]
        return new.map { Line(row: $0) }
            + machines.flatMap {
                headed($0, ranked($0, matching: query, folds: folds, branch: branch), isAlone: isAlone)
            }
    }

    // Names no machine until there is a second one, as the sidebar does.
    private static func headed(_ machine: MachineGroups, _ lines: [Line], isAlone: Bool) -> [Line] {
        let title = isAlone ? SidebarSectionItem.workspacesTitle : MachineWorkspaces.title(of: machine.machine)
        return lines.isEmpty ? [] : [Line(row: .header(title))] + lines
    }

    private static func lines(of group: Group, folds: WorkspacePickerFolds) -> [Line] {
        let (open, closed) = split(group)
        let fold = fold(over: closed, in: group) { folds.isUnfolded($0, searchMatches: nil) }
        let unfolded = fold?.isUnfolded == true ? failure(in: group) + closed : []
        return [Line(row: open[0], fold: fold, read: group.unread?.read)]
            + (open.dropFirst() + unfolded).map { Line(row: $0, fold: fold) }
    }

    private static func failure(in group: Group) -> [Row] {
        guard let unread = group.unread, unread.read != .loading else { return [] }
        return [.unreadWorktrees(unread.workspace, name: title(of: group.rows[0]), unread.read)]
    }

    private static func split(_ group: Group) -> (open: [Row], closed: [Row]) {
        (group.rows.filter { !$0.isClosedWorktree }, group.rows.filter(\.isClosedWorktree))
    }

    private static func fold(over closed: [Row], in group: Group, isUnfolded: (URL) -> Bool) -> Fold? {
        let parent: Workspace
        switch (closed + failure(in: group)).first {
        case .worktree(_, let workspace), .unreadWorktrees(let workspace, _, _): parent = workspace
        default: return nil
        }
        let workspace = parent.path.standardizedFileURL
        return Fold(workspace: workspace, count: closed.isEmpty ? nil : closed.count, isUnfolded: isUnfolded(workspace))
    }

    // Ranks within each placement, so a worktree never leaves its parent and an open group never drops below a closed one.
    // A query that names another machine keeps everything on it, below what the query names itself.
    private static func ranked(
        _ machine: MachineGroups, matching query: String, folds: WorkspacePickerFolds,
        branch: (RunningWorkspace) -> String?
    ) -> [Line] {
        let isNamed = machine.machine.flatMap { FuzzyMatch.score(query, $0) } != nil
        let scored = machine.groups.compactMap {
            group -> (placement: Placement, score: Int, title: String, lines: [Line])? in
            func matches(_ row: Row) -> Bool { score(row, query, branch: branch) != nil }
            let (open, closed) = split(group)
            let lead = open[0]
            let leadScore = score(lead, query, branch: branch)
            let best =
                leadScore ?? group.rows.dropFirst().compactMap { score($0, query, branch: branch) }.max()
            guard best != nil || isNamed else { return nil }
            let keepsOpen = leadScore != nil || isNamed
            let closedMatches = closed.filter(matches)
            let fold = fold(over: closed, in: group) {
                folds.isUnfolded($0, searchMatches: !closedMatches.isEmpty)
            }
            let children = open.dropFirst().filter { keepsOpen || matches($0) }
            let unfolded = closedMatches.isEmpty ? failure(in: group) + closed : closedMatches
            return (
                group.placement, best ?? .min, title(of: lead),
                [Line(row: lead, isContext: !keepsOpen, fold: fold, read: group.unread?.read)]
                    + (children + (fold?.isUnfolded == true ? unfolded : [])).map { Line(row: $0, fold: fold) }
            )
        }
        return [Placement.here, .elsewhere, .closed].flatMap { placement in
            scored.filter { $0.placement == placement }
                .enumerated()
                .sorted { a, b in
                    if a.element.score != b.element.score { return a.element.score > b.element.score }
                    guard placement == .closed else { return a.offset < b.offset }
                    return a.element.title.localizedCaseInsensitiveCompare(b.element.title) == .orderedAscending
                }
                .flatMap(\.element.lines)
        }
    }

    // A renamed worktree shows its name, any other its branch, as its sidebar row does.
    static func title(of running: RunningWorkspace, branch: String?) -> String {
        guard running.isWorktree else { return running.name }
        return running.pinnedName ?? branch ?? running.originName ?? running.name
    }

    private static func title(of row: Row) -> String {
        switch row {
        case .closedParent(_, let entry?), .workspace(let entry), .machineWorkspace(let entry, _): return entry.title
        case .open(let running), .elsewhere(let running), .closedParent(let running, nil): return running.name
        case .worktree(let worktree, _): return worktree.name
        case .header, .newWorkspace, .newOnMachine, .add, .unreadWorktrees: return ""
        }
    }

    static func names(of row: Row, branch: (RunningWorkspace) -> String? = { _ in nil }) -> [String] {
        switch row {
        case .header, .newWorkspace, .newOnMachine, .closedParent(_, nil), .unreadWorktrees: return []
        case .add: return ["Add Workspace"]
        case .closedParent(_, let entry?), .workspace(let entry), .machineWorkspace(let entry, _): return [entry.title]
        case .open(let running), .elsewhere(let running):
            guard running.isWorktree else { return [running.name, running.configuredTitle].compactMap { $0 } }
            let branch = branch(running)
            return [
                title(of: running, branch: branch), branch ?? running.originName, running.folder.lastPathComponent,
                running.name,
            ].compactMap { $0 }
        case .worktree(let worktree, _): return [worktree.path.lastPathComponent, worktree.name]
        }
    }

    static func score(_ row: Row, _ query: String, branch: (RunningWorkspace) -> String? = { _ in nil }) -> Int? {
        names(of: row, branch: branch).compactMap { FuzzyMatch.score(query, $0) }.max()
    }

    // Fuzzy scores tie a whole name with a prefix of a longer one, so typing a name in full picks that row.
    static func isNamed(_ row: Row, _ query: String, branch: (RunningWorkspace) -> String? = { _ in nil }) -> Bool {
        names(of: row, branch: branch).contains { $0.caseInsensitiveCompare(query) == .orderedSame }
    }

    static func isSpelling(_ row: Row, _ query: String) -> Bool {
        names(of: row).contains { $0.range(of: query, options: [.anchored, .caseInsensitive]) != nil }
    }

    // Built from every running row, never the filtered ones: a query must not make a workspace look closed.
    private static func listed(
        _ open: [RunningWorkspace], _ elsewhere: [RunningWorkspace]
    ) -> Set<URL> {
        Set((open + elsewhere).filter { $0.id != nil }.map { $0.folder.standardizedFileURL })
    }

    // A worktree is cut at the repo root, so the open row sits at the parent's mirrored subfolder inside it.
    private static func isListed(
        _ worktree: Worktree, parent: Workspace, among listed: Set<URL>
    ) -> Bool {
        listed.contains(worktree.path.standardizedFileURL)
            || listed.contains(mirror(of: parent, in: worktree))
    }

    // A worktree is cut at the repo root, so it also reads as open when the mirrored subfolder is.
    static func worktreeOpenState(
        _ worktree: Worktree, parent: Workspace, openState: (URL) -> WorkspaceOpenState
    ) -> WorkspaceOpenState {
        .strongest([openState(mirror(of: parent, in: worktree)), openState(worktree.path)])
    }

    static func mirror(of parent: Workspace, in worktree: Worktree) -> URL {
        GitRepo.mirrorPath(parent.path, from: GitRepoStatus.repoRoot(parent.path, on: .thisMac), into: worktree.path)
    }

    static func droppingOrphanedGhosts(_ rows: [RunningWorkspace]) -> [RunningWorkspace] {
        rows.indices.compactMap { index in
            let row = rows[index]
            guard row.id == nil else { return row }
            let next = rows.indices.contains(index + 1) ? rows[index + 1] : nil
            return next?.isWorktree == true && next?.window == row.window ? row : nil
        }
    }
}
