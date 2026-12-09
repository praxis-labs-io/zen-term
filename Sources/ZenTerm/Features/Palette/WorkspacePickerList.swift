import Foundation

enum WorkspacePickerList {
    enum Row {
        case newWorkspace
        case open(RunningWorkspace)
        case elsewhere(RunningWorkspace)
        case closedParent(RunningWorkspace, entry: Workspace?)
        case add
        case workspace(Workspace)
        case worktree(Worktree, parent: Workspace)
        case host(SSHHostID)
        case newOnMachine(String)
        case machineWorkspace(Workspace, machine: String)
        // An open workspace on another machine that no configured row of that machine stands for.
        case machineOpen(RunningWorkspace, isHere: Bool)
    }

    enum State: String {
        case current = "Current"
        case open = "Open"
        case otherWindow = "Other window"
    }

    enum Placement { case here, elsewhere, closed, host, machine }

    // Another machine's configured workspaces list under its New Workspace row.
    struct MachineEntries {
        let machine: String
        let workspaces: [Workspace]
    }

    struct Group {
        let placement: Placement
        var rows: [Row]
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

    // A worktree mirrors its parent's configuration, so its unopened siblings join the first group its parent leads.
    static func groups(
        open: [RunningWorkspace], elsewhere: [RunningWorkspace], entries: [Workspace], hosts: [SSHHostID],
        listings: [URL: WorktreeListing], configured: Set<URL>, owners: [URL: URL], machines: [MachineEntries] = []
    ) -> [Group] {
        let onMachines = open.map { ($0, true) } + elsewhere.map { ($0, false) }
        let open = open.filter { $0.machine == nil }
        let elsewhere = elsewhere.filter { $0.machine == nil }
        let listed = listed(open, elsewhere)
        var placed: Set<URL> = []
        func entry(at folder: URL) -> Workspace? {
            entries.first { $0.path.standardizedFileURL == folder.standardizedFileURL }
        }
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

        var groups: [Group] = []
        var leads: Set<URL> = listed
        for (running, placement) in [(open, Placement.here), (elsewhere, .elsewhere)] {
            for members in grouped(running) {
                let lead = members[0]
                let folder = lead.folder.standardizedFileURL
                let parent = entry(at: folder)
                let opensParent = !leads.contains(folder)
                leads.insert(folder)
                var rows: [Row] = [
                    lead.id == nil ? .closedParent(lead, entry: opensParent ? parent : nil) : row(lead, placement)
                ]
                rows += members.dropFirst().map { row($0, placement) }
                if let parent { rows += closedWorktrees(of: parent) }
                groups.append(Group(placement: placement, rows: rows))
            }
        }
        for workspace in entries where !leads.contains(workspace.path.standardizedFileURL) {
            groups.append(Group(placement: .closed, rows: [.workspace(workspace)] + closedWorktrees(of: workspace)))
        }
        return groups + hosts.map { Group(placement: .host, rows: [.host($0)]) }
            + machines.map { entries in
                Group(
                    placement: .machine,
                    rows: [.newOnMachine(entries.machine)]
                        + entries.workspaces.map { .machineWorkspace($0, machine: entries.machine) }
                        + onMachines.filter { running, _ in
                            running.id != nil && running.machine == entries.machine
                                && !(running.isConfigured
                                    && entries.workspaces.contains {
                                        $0.path.standardizedFileURL.path == running.folder.standardizedFileURL.path
                                    })
                        }.map { .machineOpen($0, isHere: $1) })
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

    static func list(_ groups: [Group], query: String?) -> [Row] {
        guard let query else { return groups.flatMap(\.rows) + [.add] }
        return [.newWorkspace] + ranked(groups, matching: query).flatMap { $0 } + [.add]
    }

    // Ranks within each placement, so a worktree never leaves its parent and an open group never drops below a closed one.
    private static func ranked(_ groups: [Group], matching query: String) -> [[Row]] {
        let scored = groups.compactMap { group -> (placement: Placement, score: Int, title: String, rows: [Row])? in
            let lead = group.rows[0]
            let leadScore = score(lead, query)
            let children = Array(group.rows.dropFirst())
            let hits = leadScore != nil ? children : children.filter { score($0, query) != nil }
            guard let best = leadScore ?? hits.compactMap({ score($0, query) }).max() else { return nil }
            return (group.placement, best, title(of: lead), [lead] + hits)
        }
        return [Placement.here, .elsewhere, .closed, .host, .machine].flatMap { placement in
            scored.filter { $0.placement == placement }
                .enumerated()
                .sorted { a, b in
                    if a.element.score != b.element.score { return a.element.score > b.element.score }
                    guard placement == .closed else { return a.offset < b.offset }
                    return a.element.title.localizedCaseInsensitiveCompare(b.element.title) == .orderedAscending
                }
                .map(\.element.rows)
        }
    }

    private static func title(of row: Row) -> String {
        switch row {
        case .closedParent(_, let entry?), .workspace(let entry), .machineWorkspace(let entry, _): return entry.title
        case .newOnMachine(let machine): return machine
        case .open(let running), .elsewhere(let running), .closedParent(let running, nil), .machineOpen(let running, _):
            return running.name
        case .worktree(let worktree, _): return worktree.name
        case .host(let host): return GeneralConfig.current.displayName(of: host)
        case .newWorkspace, .add: return ""
        }
    }

    static func names(of row: Row) -> [String] {
        switch row {
        case .newWorkspace, .add, .closedParent(_, nil): return []
        case .closedParent(_, let entry?), .workspace(let entry), .machineWorkspace(let entry, _): return [entry.title]
        case .newOnMachine(let machine): return [MachineWorkspaces.newTitle(on: machine)]
        case .open(let running), .elsewhere(let running), .machineOpen(let running, _): return [running.name]
        case .worktree(let worktree, _): return [worktree.path.lastPathComponent, worktree.name]
        case .host(let host): return [GeneralConfig.current.displayName(of: host), host.alias]
        }
    }

    static func score(_ row: Row, _ query: String) -> Int? {
        names(of: row).compactMap { FuzzyMatch.score(query, $0) }.max()
    }

    // Fuzzy scores tie a whole name with a prefix of a longer one, so typing a name in full picks that row.
    static func isNamed(_ row: Row, _ query: String) -> Bool {
        names(of: row).contains { $0.caseInsensitiveCompare(query) == .orderedSame }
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
