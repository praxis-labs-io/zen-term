import CoreGraphics
import TerminalKit

enum SurfaceEvent {
    case scrollPosition(TerminalScrollPosition)
    case selectionChanged
    case search(SearchController.Event)
    case recordLoaded(SurfaceID, PaneRecord)
    case labelsChanged(SurfaceID, [String: String])
    case openRemoteFile(RemoteFileLink)
    case openRemotePage(RemoteWebLink)
    case heldLink(HeldLink)
    case menuWanted(at: CGPoint, link: TerminalLink?)
}
