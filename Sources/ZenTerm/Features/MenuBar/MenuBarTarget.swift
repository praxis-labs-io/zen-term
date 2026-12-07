// Where choosing a menu bar row takes the person once the layout reopens.
enum MenuBarTarget: Equatable {
    case layout
    case settings
    case workspace(pane: Int)
    case pane(Int)
}
