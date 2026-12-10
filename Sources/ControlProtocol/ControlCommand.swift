/// The `cmd` of a request.
public enum ControlCommand: String, Codable, Sendable, CaseIterable {
    case hello
    case list
    case workspaceOpen = "workspace.open"
    case workspaceNew = "workspace.new"
    case workspaceSwitch = "workspace.switch"
    case workspaceRename = "workspace.rename"
    case workspaceClose = "workspace.close"
    case tabNew = "tab.new"
    case tabSelect = "tab.select"
    case tabRename = "tab.rename"
    case tabClose = "tab.close"
    case paneSplit = "pane.split"
    case paneCanSplit = "pane.can_split"
    case paneFocus = "pane.focus"
    case paneClose = "pane.close"
    case paneSend = "pane.send"
    case paneKeys = "pane.keys"
    case paneInterrupt = "pane.interrupt"
    case paneRead = "pane.read"
    case paneRun = "pane.run"
    case paneGet = "pane.get"
    case paneWait = "pane.wait"
    case worktreeList = "worktree.list"
    case worktreeCreate = "worktree.create"
    case worktreeRemove = "worktree.remove"
    case action
    case awakeOn = "awake.on"
    case awakeOff = "awake.off"
    case awakeStatus = "awake.status"
    case sshAskpass = "ssh.askpass"
}
