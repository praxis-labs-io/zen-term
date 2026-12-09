// Where an Agents row's pane sits: its workspace's name, and whether that workspace's machine is offline.
struct AgentPlace {
    let name: String
    // Sidebar position, so rows sharing a state keep still: workspace, tab, then the surface within it.
    let position: [Int]
    var isOffline = false

    var listed: SidebarAgentItem.Place { SidebarAgentItem.Place(name: name, order: position[0]) }
}
