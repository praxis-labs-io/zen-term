import LayoutKit
import TerminalKit

// The panes an incoming layout moves inside one window, between the tab each left and the one that takes it.
final class LayoutTransit {
    private var live: [LayoutRelocation.Pane: PaneInTransit] = [:]
    // A pane that changes window is built again there, and the document stores no terminal's token.
    var tokenByAddress: [String: Int] = [:]

    func hold(_ pane: PaneInTransit, as id: LayoutRelocation.Pane) { live[id] = pane }

    func holds(_ stored: LayoutDocument.Terminal) -> Bool {
        LayoutRelocation.Pane(stored).map { live[$0] != nil } ?? false
    }

    func take(_ stored: LayoutDocument.Terminal) -> PaneInTransit? {
        LayoutRelocation.Pane(stored).flatMap(take)
    }

    func take(_ id: LayoutRelocation.Pane) -> PaneInTransit? { live.removeValue(forKey: id) }

    func namingToken(of stored: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
        guard let token = stored.terminal.flatMap({ tokenByAddress[$0] }) else { return stored }
        var stored = stored
        stored.pane = token
        return stored
    }
}
