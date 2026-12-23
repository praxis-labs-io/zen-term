import TabKit
import TerminalKit

// Decides whether a pane can move to its parent agent's float, and which tab holds that float. The pane ends with its
// parent again, as before a Dock.
@MainActor
struct PaneFloatMove {
    // `machine` is the pane's workspace's, nil for this Mac. `offlineMachine` is set while that machine is not connected.
    struct Pane {
        var isFloat = false
        var isPage = false
        var parent: Int?
        var machine: String?
        var offlineMachine: String?
    }

    // `hasAgent` is whether an agent runs in the pane or in one above it. A float with none closes.
    struct Parent {
        var tab: TabID
        var machine: String?
        var isInThisWindow = true
        var hasAgent = true
    }

    // Each is nil for a pane that is not open.
    let pane: (Int) -> Pane?
    let parent: (Int) -> Parent?

    func target(of token: Int) -> Result<TabID, PaneMove.Refusal> {
        guard let pane = pane(token) else { return .failure(.gone) }
        if pane.isFloat { return .failure(.float) }
        if pane.isPage { return .failure(.page) }
        guard let token = pane.parent else { return .failure(.noParent) }
        guard let parent = parent(token) else { return .failure(.parentClosed) }
        guard parent.hasAgent else { return .failure(.parentAgentEnded) }
        guard parent.isInThisWindow else { return .failure(.otherWindow) }
        guard parent.machine == pane.machine else { return .failure(.otherMachine(parent.machine)) }
        if let machine = pane.offlineMachine { return .failure(.offline(machine)) }
        return .success(parent.tab)
    }

    // The server call runs before the pane moves, so a pane it refused stays as it was. `move` decides again, since the
    // parent can close while the call is out. The pane then stays put and ends with its parent, which `endsAgain` records.
    // A second request that was out at the same time finds the pane moved, and has what it asked for.
    func run(
        _ token: Int, at address: String?, endWithParent: (String) async throws -> Void, endsAgain: () -> Void,
        move: () -> Result<TabID, PaneMove.Refusal>
    ) async -> Result<TabID, PaneMove.Refusal> {
        if case .failure(let refusal) = target(of: token) { return .failure(refusal) }
        guard let address else { return .failure(.notStarted) }
        do {
            try await endWithParent(address)
        } catch let error as ParentCallUnsupported {
            return .failure(.serverNeedsUpdate(machine: error.machine))
        } catch {
            return .failure(.serverFailed(error.localizedDescription))
        }
        endsAgain()
        let moved = move()
        if moved == .failure(.float), let parent = pane(token)?.parent.flatMap(parent) { return .success(parent.tab) }
        return moved
    }
}
