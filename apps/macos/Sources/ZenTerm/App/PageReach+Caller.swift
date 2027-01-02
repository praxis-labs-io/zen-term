import ControlProtocol
import Foundation
import ZenTermCore

extension PageReach {
    // Nil for a pane outside any agent, and for one on another machine, which `relayed_refusal` limits.
    init?(caller: ControlCaller?, agentAtOrAbove: (Int) -> String?, parents: () -> [Int64: Int64]) {
        guard caller?.terminal == nil, let token = caller?.pane, let agent = agentAtOrAbove(token) else { return nil }
        self.init(caller: Int64(token), agent: agent, parents: parents())
    }

    func refuses(_ cmd: ControlCommand, pageOf owner: PageOwner) -> Bool {
        controlPageReachRefusal(command: cmd.rawValue, owner: owner, reach: self) != nil
    }
}

extension ControlResponder {
    private static let directAgentNamespace = UUID()

    func pageAgent(atOrAbove token: Int) -> String? {
        guard let root = openPane(token: token)?.window.agentPane(atOrAbove: token), openPane(token: root) != nil
        else { return nil }
        if let address = persistentAddress(ofPane: root) { return "server:\(address)" }
        return "app:\(Self.directAgentNamespace):\(root)"
    }

    // Nil for a pane whose program runs in the app, with no server terminal.
    func persistentAddress(ofPane token: Int) -> String? {
        guard let place = openPane(token: token) else { return nil }
        return place.pane.surface.flatMap { place.window.terminalServer?.persistentAddress(of: $0) }
    }

    func pageReach(for request: ControlRequest) -> PageReach? {
        PageReach(
            caller: request.caller, agentAtOrAbove: pageAgent,
            parents: {
                let started = windows().flatMap { $0.terminals() }.compactMap { _, pane in
                    pane.record.parent.map { (Int64(pane.token), Int64($0)) }
                }
                return Dictionary(started) { first, _ in first }
            })
    }
}
