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

    // One machine's rows: a folder's workspace with its worktrees, each in the list's order, placed by its first member.
    // A second workspace at a folder is a block of its own.
    nonisolated static func blocks<Item>(
        of items: [Item], folder: (Item) -> String?, isWorktree: (Item) -> Bool
    ) -> [[Item]] {
        var blocks: [[Item]] = []
        var byFolder: [String: Int] = [:]
        var led: Set<String> = []
        for item in items {
            guard let folder = folder(item), isWorktree(item) || led.insert(folder).inserted else {
                blocks.append([item])
                continue
            }
            if let at = byFolder[folder] {
                blocks[at].append(item)
            } else {
                byFolder[folder] = blocks.count
                blocks.append([item])
            }
        }
        return blocks
    }

    private static func blocks(of workspaces: [WorkspaceController]) -> [[WorkspaceController]] {
        blocks(of: workspaces, folder: { groupFolder(of: $0) }, isWorktree: { $0.origin != nil })
    }

    // A workspace opening at a folder joins after that folder's block, so the block keeps its place as members close.
    static func adding(_ workspace: WorkspaceController, to workspaces: [WorkspaceController]) -> [WorkspaceController]
    {
        let blocks = blocks(of: workspaces.filter { $0.machineID == workspace.machineID })
        let folder = groupFolder(of: workspace)
        let block = folder.flatMap { folder in blocks.first { groupFolder(of: $0[0]) == folder } }
        let last = workspaces.lastIndex { $0 === block?.last }
        var added = workspaces
        added.insert(workspace, at: last.map { $0 + 1 } ?? workspaces.count)
        return added
    }

    // The open workspace a row stands for. A closed workspace's row stands for the first worktree under it.
    static func member(at row: SidebarRowID, in workspaces: [WorkspaceController]) -> WorkspaceController? {
        switch row {
        case .workspace(let id): return workspaces.first { $0.id == id }
        case .ghost(let folder, let machine):
            return workspaces.first { $0.machineID == machine && groupFolder(of: $0) == folder }
        }
    }

    // Whether a row is an open worktree, which never leaves its block.
    static func staysInBlock(_ row: SidebarRowID, in workspaces: [WorkspaceController]) -> Bool {
        guard case .workspace = row else { return false }
        return member(at: row, in: workspaces)?.origin != nil
    }

    // What a row reorders among: its block's worktrees for a worktree, its machine's blocks for any other.
    static func peers(of row: SidebarRowID, in workspaces: [WorkspaceController]) -> [[WorkspaceController]] {
        guard let moved = member(at: row, in: workspaces) else { return [] }
        let blocks = blocks(of: workspaces.filter { $0.machineID == moved.machineID })
        guard staysInBlock(row, in: workspaces) else { return blocks }
        let block = blocks.first { $0.contains { $0 === moved } } ?? []
        return block.filter { $0.origin != nil }.map { [$0] }
    }

    // The list with what `row` stands for moved `step` places down among its peers, up when negative, as far as the
    // last of them. Nil when it is already there.
    static func moving(
        _ row: SidebarRowID, by step: Int, in workspaces: [WorkspaceController]
    ) -> [WorkspaceController]? {
        var peers = peers(of: row, in: workspaces)
        guard let member = member(at: row, in: workspaces),
            let from = peers.firstIndex(where: { $0.contains { $0 === member } })
        else { return nil }
        let to = from + min(max(step, -from), peers.count - 1 - from)
        guard to != from else { return nil }
        peers.insert(peers.remove(at: from), at: to)
        return replacing(peers.flatMap { $0 }, in: workspaces)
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
        blocks(of: workspaces).flatMap { block -> [Entry] in
            let worktrees = block.filter { $0.origin != nil }
            let lead = block.first { $0.origin == nil }.map { Entry.workspace($0.id) }
            let ghost = worktrees.first?.origin.map { Entry.ghost($0.parent) }
            return [lead ?? ghost].compactMap { $0 } + worktrees.map { .worktree($0.id) }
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
