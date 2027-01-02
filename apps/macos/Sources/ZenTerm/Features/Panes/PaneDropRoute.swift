// The path a pane dropped on a slot of the shown tab takes through its window.
enum PaneDropRoute: Equatable {
    case refused
    case move
    case place
    // A pane of one of the tab's drawers trades places with a tiled pane, which goes to that drawer.
    case exchange

    init(offline: Bool, isTiledHere: Bool, tradesPlaces: Bool) {
        self = offline ? .refused : isTiledHere ? .place : tradesPlaces ? .exchange : .move
    }
}
