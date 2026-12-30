import ControlProtocol
import Foundation

struct PageCallerScope {
    struct Ownership {
        let agentID: String?
        let opener: Int?
    }

    let caller: Int
    let agentID: String
    let parentOf: (Int) -> Int?

    init?(caller: ControlCaller?, agentAtOrAbove: (Int) -> String?, parentOf: @escaping (Int) -> Int?) {
        guard caller?.terminal == nil, let token = caller?.pane, let agentID = agentAtOrAbove(token) else {
            return nil
        }
        self.caller = token
        self.agentID = agentID
        self.parentOf = parentOf
    }

    func refusal(of command: ControlCommand, owner: Ownership?) -> ControlError? {
        guard RelayedCallerScope.pageCommands.contains(command), let owner else { return nil }
        if owner.agentID == agentID {
            var seen: Set<Int> = []
            var opener = owner.opener
            while let token = opener, seen.insert(token).inserted {
                if token == caller { return nil }
                opener = parentOf(token)
            }
        }
        return ControlError(.notFound, "No page answers to that address.")
    }

    // The caller's own tab shows that the place is taken, so saying so there reveals nothing. Another tab's stays hidden.
    func replacementRefusal(
        in container: SinglePaneContainer, owner: Ownership?, inCallersTab: Bool
    ) -> ControlError? {
        guard let hidden = refusal(of: .paneClose, owner: owner) else { return nil }
        guard inCallersTab else { return hidden }
        return ControlError(
            .refused,
            "A page this pane can't replace holds \(container.name). Open yours with --tab in place of "
                + "\(container.isScratch ? "--scratch" : "--drawer").")
    }

    @MainActor
    func refusal(of command: ControlCommand, targeting pane: PaneHandle) -> ControlError? {
        refusal(of: command, owner: Self.ownership(of: pane))
    }

    @MainActor
    static func ownership(of pane: PaneHandle) -> Ownership? {
        pane.page.map { Ownership(agentID: $0.agentID, opener: pane.record.parent) }
    }
}

extension ControlResponder {
    private static let directAgentNamespace = UUID()

    func pageAgent(atOrAbove token: Int) -> String? {
        guard let root = locate(pane: token)?.window.agentPane(atOrAbove: token), locate(pane: root) != nil
        else { return nil }
        if let address = persistentAddress(ofPane: root) { return "server:\(address)" }
        return "app:\(Self.directAgentNamespace):\(root)"
    }

    // Nil for a pane whose program runs in the app, with no server terminal.
    func persistentAddress(ofPane token: Int) -> String? {
        guard let place = locate(pane: token) else { return nil }
        return place.pane.surface.flatMap { place.window.terminalServer?.persistentAddress(of: $0) }
    }

    func localPageScope(for request: ControlRequest) -> PageCallerScope? {
        PageCallerScope(
            caller: request.caller, agentAtOrAbove: pageAgent, parentOf: { locate(pane: $0)?.pane.record.parent })
    }

    func localPageRefusal(_ request: ControlRequest) -> ControlError? {
        guard RelayedCallerScope.pageCommands.contains(request.cmd), let scope = localPageScope(for: request)
        else { return nil }
        let target =
            pages.page(request.args.pane, for: request)?.pane ?? (try? pane(request.args.pane, for: request).get().pane)
        return target.flatMap { scope.refusal(of: request.cmd, targeting: $0) }
    }
}
