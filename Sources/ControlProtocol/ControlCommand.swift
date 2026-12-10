/// The `cmd` of a request.
public enum ControlCommand: String, Codable, Sendable, CaseIterable {
    case view
    case workspaceOpen = "workspace.open"
    case workspaceSwitch = "workspace.switch"
    case workspaceRename = "workspace.rename"
    case workspaceClose = "workspace.close"
    case tabSelect = "tab.select"
    case tabRename = "tab.rename"
    case tabClose = "tab.close"
    case paneCanSplit = "pane.can_split"
    case paneFocus = "pane.focus"
    case paneClose = "pane.close"
    case panePlace = "pane.place"
    case worktreeList = "worktree.list"
    case worktreeCreate = "worktree.create"
    case worktreeRemove = "worktree.remove"
    case action
    case awakeOn = "awake.on"
    case awakeOff = "awake.off"
    case awakeStatus = "awake.status"
    case sshAskpass = "ssh.askpass"
}
