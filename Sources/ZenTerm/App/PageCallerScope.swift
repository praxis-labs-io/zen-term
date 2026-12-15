import ControlProtocol

struct PageCallerScope {
    struct Ownership {
        let agentPane: Int?
        let opener: Int?
    }

    let caller: Int
    let agentPane: Int
    let parentOf: (Int) -> Int?

    init?(caller: ControlCaller?, agentAtOrAbove: (Int) -> Int?, parentOf: @escaping (Int) -> Int?) {
        guard caller?.terminal == nil, let token = caller?.pane, let agentPane = agentAtOrAbove(token) else {
            return nil
        }
        self.caller = token
        self.agentPane = agentPane
        self.parentOf = parentOf
    }

    func refusal(of command: ControlCommand, owner: Ownership?) -> ControlError? {
        guard RelayedCallerScope.pageCommands.contains(command), let owner else { return nil }
        if owner.agentPane == agentPane {
            var seen: Set<Int> = []
            var opener = owner.opener
            while let token = opener, seen.insert(token).inserted {
                if token == caller { return nil }
                opener = parentOf(token)
            }
        }
        return ControlError(.notFound, "No web pane answers to that address.")
    }

    @MainActor
    func refusal(of command: ControlCommand, targeting pane: PaneHandle) -> ControlError? {
        refusal(
            of: command,
            owner: pane.page.map { Ownership(agentPane: $0.agentPane, opener: pane.record.parent) })
    }
}

extension ControlResponder {
    func pageAgent(atOrAbove token: Int) -> Int? {
        locate(pane: token)?.window.agentPane(atOrAbove: token)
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
