import TerminalKit

enum SurfaceEvent {
    case scrollPosition(TerminalScrollPosition)
    case selectionChanged
    case search(SearchController.Event)
    case recordLoaded
    case openRemoteFile(RemoteFileLink)
    case heldLink(HeldLink)
}
