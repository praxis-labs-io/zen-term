import LayoutKit

nonisolated struct IncomingScratchPlan: Equatable {
    enum Current: Equatable {
        case terminal(address: String?)
        case page(token: Int, agentID: String?)
    }

    enum Arrival: Equatable {
        case direct(LayoutDocument.Terminal)
        case adopting(LayoutDocument.Terminal)
    }

    enum Action: Equatable {
        case keep
        case followPage(LayoutDocument.Terminal)
        case replace(endsCurrent: Bool, arrival: Arrival?, reveals: Bool)
    }

    let action: Action

    init(current: Current?, listed: LayoutDocument.Tab, inTransit: Bool, wasShown: Bool) {
        let stored = listed.scratch
        if let current, Self.keeps(current, for: stored) {
            if case .page = current, let stored, stored.page != nil {
                action = .followPage(stored)
            } else {
                action = .keep
            }
            return
        }
        guard let stored else {
            action = current == nil ? .keep : .replace(endsCurrent: true, arrival: nil, reveals: false)
            return
        }
        let arrival: Arrival? =
            if stored.page != nil || inTransit {
                .direct(stored)
            } else if Self.isOnlyInScratch(stored, of: listed) {
                .adopting(stored)
            } else {
                nil
            }
        if current == nil, arrival == nil {
            action = .keep
            return
        }
        action = .replace(endsCurrent: current != nil, arrival: arrival, reveals: wasShown && arrival != nil)
    }

    // A Scratch with no address yet has nothing to attach, and a merge can leave one address in two places.
    static func isOnlyInScratch(_ stored: LayoutDocument.Terminal, of tab: LayoutDocument.Tab) -> Bool {
        guard let address = stored.terminal else { return false }
        return tab.terminals.filter { $0.terminal == address }.count == 1
    }

    static func keeps(_ current: Current, for stored: LayoutDocument.Terminal?) -> Bool {
        switch current {
        case .page(let token, let agentID):
            token == stored?.page?.token && agentID == stored?.page?.agentID
        case .terminal(let shown):
            if stored?.page != nil {
                false
            } else if let shown, let named = stored?.terminal {
                shown == named
            } else {
                true
            }
        }
    }
}
