import ZenTermCore

extension ToolbarButton {
    static let groups: [[ToolbarButton]] = [
        [.newTab],
        [.bottomDrawer, .rightDrawer, .scratch],
    ]

    var displayName: String {
        switch self {
        case .newTab: return "New Tab"
        case .bottomDrawer: return "Bottom Drawer"
        case .rightDrawer: return "Right Drawer"
        case .scratch: return "Scratch"
        case .commandPalette: return "Command Palette"
        case .keepAwake: return "Keep Awake"
        case .settings: return "Settings"
        }
    }
}
