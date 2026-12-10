import LayoutKit

// The running terminals restored and adopted panes reattach to, by the pane token each pane's start carries.
final class PaneReattachments {
    // Each taken by its pane's first start.
    private var addressByToken: [Int: String] = [:]
    // Adopted terminals a pane has yet to reach: one that ended meanwhile closes its pane, where a restored pane starts fresh.
    private var adoptions: Set<String> = []

    // A pane without a free token gets a fresh one to carry.
    func reattaching(_ terminal: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
        guard let address = terminal.terminal else { return terminal }
        var terminal = terminal
        let token =
            terminal.pane.flatMap { NavRegistry.shared.isLive(token: $0) || addressByToken[$0] != nil ? nil : $0 }
            ?? NavRegistry.shared.mintToken()
        terminal.pane = token
        addressByToken[token] = address
        return terminal
    }

    func adopting(_ terminal: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
        if let address = terminal.terminal { adoptions.insert(address) }
        return reattaching(terminal)
    }

    func forget(_ terminal: LayoutDocument.Terminal) {
        if let token = terminal.pane { addressByToken[token] = nil }
        if let address = terminal.terminal { adoptions.remove(address) }
    }

    func take(token: Int) -> String? { addressByToken.removeValue(forKey: token) }

    func takeAdoption(of address: String) -> Bool { adoptions.remove(address) != nil }

    func awaits(_ address: String) -> Bool { addressByToken.values.contains(address) }
}
