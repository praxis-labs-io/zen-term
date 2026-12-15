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
    case paneDrawer = "pane.drawer"
    case paneScratch = "pane.scratch"
    case paneFocus = "pane.focus"
    case paneClose = "pane.close"
    case panePlace = "pane.place"
    case paneSnapshot = "pane.snapshot"
    case paneResize = "pane.resize"
    case pageOpen = "page.open"
    case pageNavigate = "page.navigate"
    case pageRead = "page.read"
    case pageEval = "page.eval"
    case pageConsole = "page.console"
    case pageWait = "page.wait"
    case worktreeOpen = "worktree.open"
    case worktreeClose = "worktree.close"
    case action
    case sshAskpass = "ssh.askpass"
}
