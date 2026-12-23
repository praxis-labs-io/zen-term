// The path a pane dropped on a slot of its own tab takes through its window.
enum PaneDropRoute: Equatable {
    case refused
    case move
    case place

    init(offline: Bool, fromDrawer: Bool) {
        self = offline ? .refused : fromDrawer ? .move : .place
    }
}
