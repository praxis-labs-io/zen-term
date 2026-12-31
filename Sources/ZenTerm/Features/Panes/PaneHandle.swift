import Foundation
import PageKit
import PaneKit
import TerminalKit

// A pane as the control socket finds it: its token, what it shows and where, and the name and parent `zen` gave it.
// Only a terminal has a surface id and a folder.
struct PaneHandle {
    enum Location: Equatable {
        case tree
        case drawer(DrawerEdge)
        case float
        case scratch

        var drawer: DrawerEdge? {
            guard case .drawer(let edge) = self else { return nil }
            return edge
        }
    }

    let token: Int
    let content: PaneContent
    let location: Location
    var surfaceID: SurfaceID?
    var cwd: URL?
    var record = PaneRecord()

    var surface: TerminalSurface? { content.terminal }
    var page: PageSurface? { content.page }

    var drawer: DrawerEdge? { location.drawer }

    func closes(with closing: Set<Int>) -> Bool { record.closes(with: closing) }
}

// A page a tab opens with: what it loads, and the name and parent `zen` gave it.
struct PageLaunch {
    let address: String
    var record = PaneRecord()
    var agentID: String?
}

extension PageSurface {
    // A page keeps its website store for life, so only a launch for that store loads in it.
    func takes(_ launch: PageLaunch) -> Bool { agentID == launch.agentID }

    func load(_ launch: PageLaunch, in folder: URL?) {
        viewport = nil
        let url = try? TypedAddress.url(from: launch.address, folder: folder, local: tunnel == nil)
        guard let url else { return }
        load(PageAgentNavigation(url: url))
    }
}
