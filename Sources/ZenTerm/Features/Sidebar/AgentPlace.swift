import TerminalKit

// Where an Agents row's pane sits: its workspace's name, and its machine's state while that machine is offline.
struct AgentPlace {
    let name: String
    // Sidebar position, so rows sharing a state keep still: workspace, tab, then the surface within it.
    let position: [Int]
    var offlineState: TerminalKit.Machine.State?
    var machine: String?

    var listed: SidebarAgentItem.Place { SidebarAgentItem.Place(name: name, order: position[0], machine: machine) }
}
