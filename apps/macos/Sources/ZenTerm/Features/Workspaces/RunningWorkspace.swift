import Foundation
import TerminalKit

import struct ZenTermCore.WorkspaceOrder

struct RunningWorkspace: Equatable {
    let window: Int
    // Nil for the ghost row naming the closed parent of an open worktree.
    let id: WorkspaceID?
    let name: String
    let folder: URL
    let isWorktree: Bool
    let removedWorktreeName: String?
    var pinnedName: String?
    // The name its worktree had when it opened, shown until its branch is read. Nil for a workspace.
    var originName: String?
    // The machine's current name. Nil is this Mac. Another machine's folder is a path there, never one on this Mac.
    var machine: String?
    var machineID: String?
    var isConfigured = false
    // The title its machine's file gives it, so a search still finds it once renamed.
    var configuredTitle: String?

    static func listed(
        in order: WorkspaceOrder, of workspaces: [WorkspaceController], machines: [TerminalKit.Machine], window: Int
    ) -> [RunningWorkspace] {
        let byID = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, $0) })
        return order.sections.flatMap { section -> [RunningWorkspace] in
            let machineName = section.machine.map { MachineNames.name($0, listed: machines) }
            return section.entries.compactMap { entry in
                switch entry {
                case .workspace(let id):
                    guard let workspace = byID[WorkspaceID(listed: id)] else { return nil }
                    return RunningWorkspace(
                        window: window, id: workspace.id, name: workspace.name, folder: workspace.folder,
                        isWorktree: false, removedWorktreeName: nil, machine: machineName,
                        machineID: section.machine, isConfigured: workspace.isConfigured)
                case .worktree(let id):
                    guard let workspace = byID[WorkspaceID(listed: id)] else { return nil }
                    return RunningWorkspace(
                        window: window, id: workspace.id, name: workspace.name, folder: workspace.folder,
                        isWorktree: true,
                        removedWorktreeName: workspace.isWorktreeRemoved ? workspace.origin?.name : nil,
                        pinnedName: workspace.pinnedName, originName: workspace.origin?.name,
                        machine: machineName, machineID: section.machine)
                case .ghost(let worktree):
                    guard let parent = byID[WorkspaceID(listed: worktree)]?.origin?.parent else { return nil }
                    return RunningWorkspace(
                        window: window, id: nil, name: parent.title, folder: parent.path, isWorktree: false,
                        removedWorktreeName: nil, machine: machineName, machineID: section.machine)
                }
            }
        }
    }
}
