import Foundation
import TerminalKit
import WorktreeKit

// The sidebar's order: a section per machine, this Mac first, each in the workspace list's order, a folder and its
// worktrees together.
struct WorkspaceOrder {
    enum Entry: Equatable {
        case workspace(WorkspaceID)
        case worktree(WorkspaceID)
        case ghost(Workspace)

        var workspaceID: WorkspaceID? {
            switch self {
            case .workspace(let id), .worktree(let id): return id
            case .ghost: return nil
            }
        }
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
        groupFolder(
            worktreeOf: workspace.origin?.parent.path, isConfigured: workspace.isConfigured, folder: workspace.folder)
    }

    nonisolated static func groupFolder(worktreeOf parent: URL?, isConfigured: Bool, folder: URL) -> String? {
        (parent ?? (isConfigured ? folder : nil))?.standardizedFileURL.path
    }

    // A group is a folder on one machine. It stays together in the list, so it keeps its place as members close.
    private static func blocks(of workspaces: [WorkspaceController]) -> [[WorkspaceController]] {
        var blocks: [[WorkspaceController]] = []
        for workspace in workspaces {
            if let at = blocks.firstIndex(where: { shareBlock($0[0], workspace) }) {
                blocks[at].append(workspace)
            } else {
                blocks.append([workspace])
            }
        }
        return blocks
    }

    private static func shareBlock(_ a: WorkspaceController, _ b: WorkspaceController) -> Bool {
        guard let folder = groupFolder(of: a) else { return false }
        return a.machineID == b.machineID && folder == groupFolder(of: b)
    }

    static func adding(_ workspace: WorkspaceController, to workspaces: [WorkspaceController]) -> [WorkspaceController]
    {
        let last = workspaces.lastIndex { shareBlock($0, workspace) }
        var added = workspaces
        added.insert(workspace, at: last.map { $0 + 1 } ?? workspaces.count)
        return added
    }

    // The list with `id`'s block moved `step` places down its machine's section, up when negative, as far as the
    // section's end. Nil when it is already there.
    static func moving(
        _ id: WorkspaceID, by step: Int, in workspaces: [WorkspaceController]
    ) -> [WorkspaceController]? {
        guard let moved = workspaces.first(where: { $0.id == id }) else { return nil }
        var blocks = blocks(of: workspaces.filter { $0.machineID == moved.machineID })
        guard let from = blocks.firstIndex(where: { $0.contains { $0.id == id } }) else { return nil }
        let to = from + min(max(step, -from), blocks.count - 1 - from)
        guard to != from else { return nil }
        blocks.insert(blocks.remove(at: from), at: to)
        return replacing(blocks.flatMap { $0 }, in: workspaces)
    }

    // The list with the workspaces `keys` names in its order. The rest keep their places.
    static func arranging(_ workspaces: [WorkspaceController], by keys: [UUID]) -> [WorkspaceController] {
        let place = Dictionary(keys.enumerated().map { ($1, $0) }) { first, _ in first }
        let named = workspaces.compactMap { workspace in place[workspace.key].map { (workspace, $0) } }
        return replacing(blocks(of: named.sorted { $0.1 < $1.1 }.map(\.0)).flatMap { $0 }, in: workspaces)
    }

    // Puts `ordered`, some of the list, back in its order into the places its members hold.
    private static func replacing(
        _ ordered: [WorkspaceController], in workspaces: [WorkspaceController]
    ) -> [WorkspaceController] {
        let members = Set(ordered.map(\.id))
        var next = ordered.makeIterator()
        return workspaces.map { members.contains($0.id) ? next.next() ?? $0 : $0 }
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
        var keys: [GroupKey] = []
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
            if !keys.contains(key) { keys.append(key) }
        }
        return keys.flatMap { key -> [Entry] in
            let lead = leads[key].map(Entry.workspace) ?? ghosts[key].map(Entry.ghost)
            return (lead.map { [$0] } ?? []) + (worktrees[key] ?? []).map(Entry.worktree)
        }
    }

    func foldKey(for section: Section, listed: TerminalKit.Machine?) -> String? {
        guard sections.count > 1, !section.entries.isEmpty else { return nil }
        return section.machine == nil ? SidebarFolds.thisMac : listed?.id
    }

    func foldedMachines(machines: [TerminalKit.Machine], folds: SidebarFolds) -> Set<String?> {
        guard sections.count > 1 else { return [] }
        let byID = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
        var folded: Set<String?> = []
        for section in sections {
            let listed = section.machine.flatMap { byID[$0] }
            guard let key = foldKey(for: section, listed: listed), folds.isFolded(key, state: listed?.state) else {
                continue
            }
            folded.insert(section.machine)
        }
        return folded
    }

    func position(of id: WorkspaceID, skipping folded: Set<String?> = []) -> Int? {
        navigableWorkspaces(skipping: folded).firstIndex(of: id)
    }

    func stop(after current: WorkspaceID, _ delta: Int, skipping folded: Set<String?> = []) -> WorkspaceID? {
        let all = navigableWorkspaces
        guard delta != 0, all.count > 1, let start = all.firstIndex(of: current) else { return nil }
        let visible = Set(navigableWorkspaces(skipping: folded))
        let step = delta > 0 ? 1 : -1
        for offset in 1..<all.count {
            let candidate = all[(start + step * offset + all.count) % all.count]
            if visible.contains(candidate) { return candidate }
        }
        return nil
    }

    func landing(afterClosing closing: WorkspaceID, skipping folded: Set<String?> = []) -> WorkspaceID? {
        for section in sections where !folded.contains(section.machine) {
            let peers = section.entries.compactMap(\.workspaceID)
            guard peers.count > 1, let index = peers.firstIndex(of: closing) else { continue }
            return peers[(index + 1)...].first ?? peers[..<index].last
        }
        let all = navigableWorkspaces
        guard let index = all.firstIndex(of: closing) else { return nil }
        let after = all[(index + 1)...]
        let before = all[..<index]
        let visible = Set(navigableWorkspaces(skipping: folded))
        if let next = after.first(where: visible.contains) { return next }
        if let previous = before.last(where: visible.contains) { return previous }
        return after.first ?? before.last
    }

    var navigableWorkspaces: [WorkspaceID] { navigableWorkspaces(skipping: []) }

    func navigableWorkspaces(skipping folded: Set<String?>) -> [WorkspaceID] {
        sections.filter { !folded.contains($0.machine) }.flatMap(\.entries).compactMap(\.workspaceID)
    }
}
