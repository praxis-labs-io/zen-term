import LayoutKit
import TerminalKit

// What an incoming layout moves, between the container each thing left and the one that takes it.
final class LayoutTransit {
    private var live: [LayoutRelocation.Pane: PaneInTransit] = [:]
    private var tokenByAddress: [String: Int] = [:]

    func hold(_ pane: PaneInTransit, as id: LayoutRelocation.Pane) { live[id] = pane }

    func holds(_ stored: LayoutDocument.Terminal) -> Bool {
        LayoutRelocation.Pane(stored).map { live[$0] != nil } ?? false
    }

    func take(_ stored: LayoutDocument.Terminal) -> PaneInTransit? {
        LayoutRelocation.Pane(stored).flatMap(take)
    }

    func take(_ id: LayoutRelocation.Pane) -> PaneInTransit? { live.removeValue(forKey: id) }

    // A pane that changes window is built again there, and the document stores no terminal's token.
    func letGo(token: Int, of address: String) { tokenByAddress[address] = token }

    func namingToken(of stored: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
        guard let token = stored.terminal.flatMap({ tokenByAddress[$0] }) else { return stored }
        var stored = stored
        stored.pane = token
        return stored
    }
}
