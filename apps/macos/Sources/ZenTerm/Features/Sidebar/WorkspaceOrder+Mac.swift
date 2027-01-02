import Foundation
import TerminalKit
import ZenTermCore

extension WorkspaceOrder {
    init(
        _ workspaces: [WorkspaceController], machines: [TerminalKit.Machine] = [], newerLayout: Set<String> = []
    ) {
        self = workspaceOrder(
            workspaces: workspaces.map(\.listed), machines: machines.map(\.id), newerLayout: Array(newerLayout))
    }

    var navigableWorkspaces: [WorkspaceID] { navigableWorkspaces(skipping: []) }

    func navigableWorkspaces(skipping folded: Set<String?>) -> [WorkspaceID] {
        navigable(skipping: Array(folded)).map { WorkspaceID(listed: $0) }
    }

    func stop(after current: WorkspaceID, _ delta: Int, skipping folded: Set<String?> = []) -> WorkspaceID? {
        stop(current: current.listed, delta: Int64(delta), skipping: Array(folded)).map { WorkspaceID(listed: $0) }
    }

    func landing(afterClosing closing: WorkspaceID, skipping folded: Set<String?> = []) -> WorkspaceID? {
        landing(closing: closing.listed, skipping: Array(folded)).map { WorkspaceID(listed: $0) }
    }

    static func adding(_ workspace: WorkspaceController, to workspaces: [WorkspaceController]) -> [WorkspaceController]
    {
        var added = workspaces
        added.insert(
            workspace,
            at: Int(workspaceAdding(workspace: workspace.listed, workspaces: workspaces.map(\.listed))))
        return added
    }

    static func member(at row: SidebarRowID, in workspaces: [WorkspaceController]) -> WorkspaceController? {
        workspaceAt(row: row.listed, workspaces: workspaces.map(\.listed)).flatMap { id in
            workspaces.first { $0.id.listed == id }
        }
    }

    static func staysInBlock(_ row: SidebarRowID, in workspaces: [WorkspaceController]) -> Bool {
        workspaceStaysInBlock(row: row.listed, workspaces: workspaces.map(\.listed))
    }

    static func peers(of row: SidebarRowID, in workspaces: [WorkspaceController]) -> [[WorkspaceID]] {
        workspacePeers(row: row.listed, workspaces: workspaces.map(\.listed)).map { block in
            block.map { WorkspaceID(listed: $0) }
        }
    }

    static func moving(
        _ row: SidebarRowID, by step: Int, in workspaces: [WorkspaceController]
    ) -> [WorkspaceController]? {
        workspacesMoving(row: row.listed, step: Int64(step), workspaces: workspaces.map(\.listed)).map {
            ordered(workspaces, by: $0)
        }
    }

    static func arranging(_ workspaces: [WorkspaceController], by keys: [UUID]) -> [WorkspaceController] {
        let order = keys.flatMap { key in workspaces.filter { $0.key == key }.map(\.id.listed) }
        return ordered(workspaces, by: workspacesArranging(workspaces: workspaces.map(\.listed), order: order))
    }

    private static func ordered(_ workspaces: [WorkspaceController], by ids: [Int64]) -> [WorkspaceController] {
        let byID = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id.listed, $0) })
        return ids.compactMap { byID[$0] }
    }
}

extension WorkspaceEntry {
    var workspaceID: WorkspaceID? {
        switch self {
        case .workspace(let id), .worktree(let id): return WorkspaceID(listed: id)
        case .ghost: return nil
        }
    }
}

extension WorkspaceID {
    init(listed: Int64) { self.init(raw: Int(listed)) }

    fileprivate var listed: Int64 { Int64(raw) }
}

extension WorkspaceController {
    fileprivate var listed: ListedWorkspace {
        ListedWorkspace(
            id: id.listed, machine: machineID, folder: folder.standardizedFileURL.path, configured: isConfigured,
            worktreeOf: origin?.parent.path.standardizedFileURL.path)
    }
}

extension SidebarRowID {
    fileprivate var listed: ZenTermCore.WorkspaceRow {
        switch self {
        case .workspace(let id): return .open(id: id.listed)
        case .ghost(let folder, let machine): return .ghost(folder: folder, machine: machine)
        }
    }
}
