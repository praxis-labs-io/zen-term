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
        var outlivesParent = false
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

    struct Server {
        let endWithParent: (String) async throws -> Void
        let outliveParent: (String) async throws -> Void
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

    // The server call runs before the pane moves, so a pane it refused stays as it was. The decision is made again after
    // it, since the parent can close while the call is out, and a pane refused then is set back to outlive its parent.
    // A set-back whose answer was lost is recorded as made, so the app never closes a pane its server may have kept.
    // Another Mac can move the pane to the float while the call is out, and the request then has what it asked for.
    func run(
        _ token: Int, at address: String?, on server: Server, recordOutlives: (Bool) -> Void,
        move: (TabID) -> Result<TabID, PaneMove.Refusal>
    ) async -> Result<TabID, PaneMove.Refusal> {
        if case .failure(let refusal) = target(of: token) { return .failure(refusal) }
        guard let address else { return .failure(.notStarted) }
        let outlived = pane(token)?.outlivesParent == true
        do {
            try await server.endWithParent(address)
        } catch let error as ParentCallUnsupported {
            return .failure(.serverNeedsUpdate(machine: error.machine))
        } catch is ParentCallUnconfirmed {
            return .failure(.serverUnconfirmed)
        } catch {
            return .failure(.serverFailed(error.localizedDescription))
        }
        let late: PaneMove.Refusal
        switch target(of: token) {
        case .failure(.float):
            return pane(token)?.parent.flatMap(parent).map { .success($0.tab) } ?? .failure(.float)
        case .failure(let refusal): late = refusal
        case .success(let tab):
            recordOutlives(false)
            switch move(tab) {
            case .success(let landed): return .success(landed)
            case .failure(let refusal): late = refusal
            }
        }
        guard outlived else { return .failure(late) }
        do {
            try await server.outliveParent(address)
            recordOutlives(true)
            return .failure(late)
        } catch is ParentCallUnconfirmed {
            recordOutlives(true)
            return .failure(pane(token) == nil ? late : .serverUnconfirmed)
        } catch {
            recordOutlives(false)
            return .failure(pane(token) == nil ? late : .endsWithParentNow(after: late))
        }
    }
}
