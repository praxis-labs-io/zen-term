import Foundation
import TerminalKit
import WorktreeKit

// The sidebar's order: a section per machine, this Mac first, each grouped by seat in open order.
struct WorkspaceOrder {
    enum Entry: Equatable {
        case workspace(WorkspaceID)
        case worktree(WorkspaceID)
        case ghost(Workspace)
    }

    private enum GroupKey: Hashable {
        case folder(String)
        case alone(WorkspaceID)
    }

    struct Section: Equatable {
        // The machine's id, which a rename keeps. Nil is this Mac.
        let machine: String?
        // Its current name. Nil is this Mac.
        let machineName: String?
        let entries: [Entry]
    }

    let sections: [Section]
    // Machines the Workspaces filter hides. Navigation skips their workspaces.
    let hidden: Set<String?>

    var entries: [Entry] { sections.flatMap(\.entries) }

    static func groupFolder(of workspace: WorkspaceController) -> String? {
        if let origin = workspace.origin { return origin.parent.path.standardizedFileURL.path }
        return workspace.isConfigured ? workspace.folder.standardizedFileURL.path : nil
    }

    // A group is a folder on one machine, so a workspace opening there takes the seat of that machine's group alone.
    static func seat(joining folder: String, on machine: String?, among workspaces: [WorkspaceController]) -> Int? {
        workspaces.first { $0.machineID == machine && groupFolder(of: $0) == folder }?.seat
    }

    // A machine only a workspace or a newer document names comes after the listed ones, under its last known name.
    init(
        _ workspaces: [WorkspaceController], machines: [TerminalKit.Machine] = [], newerLayout: Set<String> = [],
        hiding: Set<String?> = []
    ) {
        let listed = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        var ids: [String] = machines.map(\.id)
        for id in workspaces.compactMap(\.machineID) + newerLayout.sorted() where !ids.contains(id) {
            ids.append(id)
        }
        sections =
            [Section(machine: nil, machineName: nil, entries: Self.grouped(workspaces.filter { $0.machineID == nil }))]
            + ids.map { id in
                Section(
                    machine: id, machineName: listed[id] ?? MachineNames.name(id),
                    entries: Self.grouped(workspaces.filter { $0.machineID == id }))
            }
        hidden = Self.reconciled(hiding, machines: sections.map(\.machine))
    }

    // A machine that left takes its check with it, and a machine list left with every machine unchecked shows them all.
    static func reconciled(_ hidden: Set<String?>, machines: [String?]) -> Set<String?> {
        let kept = hidden.intersection(machines)
        return machines.allSatisfy(kept.contains) ? [] : kept
    }

    private static func grouped(_ workspaces: [WorkspaceController]) -> [Entry] {
        var seats: [(key: GroupKey, seat: Int)] = []
        var leads: [GroupKey: WorkspaceID] = [:]
        var ghosts: [GroupKey: Workspace] = [:]
        var worktrees: [GroupKey: [WorkspaceID]] = [:]
        for workspace in workspaces {
            let key: GroupKey
            if let origin = workspace.origin {
                key = .folder(origin.parent.path.standardizedFileURL.path)
                worktrees[key, default: []].append(workspace.id)
                if ghosts[key] == nil { ghosts[key] = origin.parent }
            } else {
                let folder = groupFolder(of: workspace).map(GroupKey.folder)
                key = folder.flatMap { leads[$0] == nil ? $0 : nil } ?? .alone(workspace.id)
                leads[key] = workspace.id
            }
            if !seats.contains(where: { $0.key == key }) { seats.append((key, workspace.seat)) }
        }
        return seats.sorted { $0.seat < $1.seat }.flatMap { key, _ -> [Entry] in
            let lead = leads[key].map(Entry.workspace) ?? ghosts[key].map(Entry.ghost)
            return (lead.map { [$0] } ?? []) + (worktrees[key] ?? []).map(Entry.worktree)
        }
    }

    func position(of id: WorkspaceID) -> Int? { navigableWorkspaces.firstIndex(of: id) }

    // Steps over a hidden machine's workspaces, so an active one on a machine hidden since still has a next stop.
    func stop(after current: WorkspaceID, _ delta: Int) -> WorkspaceID? {
        let line = openWorkspaces
        guard delta != 0, let start = line.firstIndex(of: current) else { return nil }
        let shown = Set(navigableWorkspaces)
        let step = delta > 0 ? 1 : line.count - 1
        return (1..<line.count).lazy.map { line[(start + $0 * step) % line.count] }.first(where: shown.contains)
    }

    // Where closing a workspace lands: the next shown one, else the one before it, else any other still open.
    func landing(closing closed: WorkspaceID) -> WorkspaceID? {
        let line = openWorkspaces
        guard let place = line.firstIndex(of: closed) else { return nil }
        let shown = Set(navigableWorkspaces)
        let after = line[(place + 1)...]
        let before = line[..<place].reversed()
        return after.first(where: shown.contains) ?? before.first(where: shown.contains) ?? after.first
            ?? before.first
    }

    // Every open workspace in sidebar order, a hidden machine's too.
    var openWorkspaces: [WorkspaceID] { Self.ids(in: entries) }

    // The workspaces the sidebar shows, which the numbered shortcuts count.
    var navigableWorkspaces: [WorkspaceID] {
        Self.ids(in: sections.filter { !hidden.contains($0.machine) }.flatMap(\.entries))
    }

    private static func ids(in entries: [Entry]) -> [WorkspaceID] {
        entries.compactMap {
            switch $0 {
            case .workspace(let id), .worktree(let id): return id
            case .ghost: return nil
            }
        }
    }
}
