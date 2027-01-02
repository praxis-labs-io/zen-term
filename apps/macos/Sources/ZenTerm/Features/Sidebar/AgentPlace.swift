import TerminalKit

// Where an Agents row's pane sits: its workspace's name, and its machine's state while that machine is offline.
struct AgentPlace {
    let name: String
    // Sidebar position, so rows sharing a state keep still: workspace, tab, then the surface within it.
    let position: [Int]
    var offlineState: TerminalKit.Machine.State?
    var machine: String?
    // Nil for a window's own float, which sits in no workspace.
    var workspace: WorkspaceID?

    init(name: String, position: [Int]) {
        self.name = name
        self.position = position
    }

    init(_ workspace: WorkspaceController, position: [Int], gate: OfflineMachineGate) {
        self.init(name: workspace.name, position: position)
        offlineState = gate.offlineState(workspace)
        machine = workspace.machineID
        self.workspace = workspace.id
    }

    var listed: SidebarAgentItem.Place {
        SidebarAgentItem.Place(name: name, order: position[0], machine: machine, workspace: workspace)
    }
}
