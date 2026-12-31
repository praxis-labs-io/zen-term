import Foundation

// The workspaces open in the window behind setup, for the example picker to list.
struct OpenWorkspaces {
    // What a window with nothing else open holds, before the person adds a folder of their own.
    static let home = OpenWorkspaces([
        RunningWorkspace(
            window: 0, id: WorkspaceID(raw: 1), name: "Home", folder: ShellLaunch.defaultCWD, isWorktree: false,
            removedWorktreeName: nil)
    ])

    let list: [RunningWorkspace]
    let current: WorkspaceID?

    init(_ list: [RunningWorkspace], current: WorkspaceID? = nil) {
        self.list = list
        self.current = current ?? list.first?.id
    }
}
