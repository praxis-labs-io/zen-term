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
        _ workspaces: [WorkspaceController], machines: [TerminalKit.Machine] = [], newerLayout: Set<String> = []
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

    func stop(after current: WorkspaceID, _ delta: Int) -> WorkspaceID? {
        let line = navigableWorkspaces
        guard delta != 0, line.count > 1, let start = line.firstIndex(of: current) else { return nil }
        return line[(start + (delta > 0 ? 1 : -1) + line.count) % line.count]
    }

    var navigableWorkspaces: [WorkspaceID] {
        entries.compactMap {
            switch $0 {
            case .workspace(let id), .worktree(let id): return id
            case .ghost: return nil
            }
        }
    }
}
