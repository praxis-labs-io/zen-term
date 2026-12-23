// The path a pane dropped on a slot of the shown tab takes through its window.
enum PaneDropRoute: Equatable {
    case refused
    case move
    case place

    init(offline: Bool, isTiledHere: Bool) {
        self = offline ? .refused : isTiledHere ? .place : .move
    }
}
