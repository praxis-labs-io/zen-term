import Foundation
import WorktreeKit

// The example picker shows the same list as setup, including folders that have not opened.
struct OpenWorkspaces: Equatable {
    // What a window with nothing else open holds, before the person adds a folder of their own.
    static let home = OpenWorkspaces([
        RunningWorkspace(
            window: 0, id: WorkspaceID(raw: 1), name: "Home", folder: ShellLaunch.defaultCWD, isWorktree: false,
            removedWorktreeName: nil)
    ])

    let list: [RunningWorkspace]
    let current: WorkspaceID?

    let opening: Set<WorkspaceID>
    let isLoading: Bool

    var open: [RunningWorkspace] { list.filter { !isOpening($0) } }

    var closedHere: [Workspace] {
        list.filter { $0.machine == nil && isOpening($0) }.map { entry(for: $0) }
    }

    var closedElsewhere: [WorkspacePickerList.MachineEntries] {
        var groups: [WorkspacePickerList.MachineEntries] = []
        for row in list where isOpening(row) {
            guard let machine = row.machine else { continue }
            if let index = groups.firstIndex(where: { $0.machine == machine }) {
                groups[index].workspaces.append(entry(for: row))
            } else {
                groups.append(.init(machine: machine, opensWorkspaces: false, workspaces: [entry(for: row)]))
            }
        }
        return groups
    }

    private func isOpening(_ row: RunningWorkspace) -> Bool { row.id.map(opening.contains) == true }

    private func entry(for row: RunningWorkspace) -> Workspace {
        Workspace(title: row.name, path: row.folder, tabs: [], env: [:])
    }

    init(
        _ list: [RunningWorkspace], current: WorkspaceID? = nil, opening: Set<WorkspaceID> = [],
        isLoading: Bool = false, marksFirstCurrent: Bool = true
    ) {
        self.list = list
        self.current = current ?? (marksFirstCurrent ? list.first?.id : nil)
        self.opening = opening
        self.isLoading = isLoading
    }
}
