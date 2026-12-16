import ControlProtocol
import Foundation

// Where a page verb goes: this machine's app, else, in a pane another Mac's app started, that app through the servers.
enum PageRoute {
    case app(ControlClient)
    case relay(AppRelay)

    static func pick(_ connection: ConnectionOptions, command: String) async throws(ZenFailure) -> PageRoute {
        let local = Result { () throws(ZenFailure) in try connection.runningClient() }
        let found = (try? local.get()) ?? nil
        let find: () async throws(ZenFailure) -> AppRelay? = { () async throws(ZenFailure) in try await AppRelay.find()
        }
        if let route = try await choose(found: found, named: connection.socket != nil, relay: find) { return route }
        _ = try local.get()
        throw .noInstance("ZenTerm is not running on this Mac. `\(command)` needs its window.")
    }

    // An app found by search that does not show this pane, such as that machine's own, yields to the app that started
    // it. `--socket` names its app outright.
    static func choose(
        found: ControlClient?, named: Bool, relay: () async throws(ZenFailure) -> AppRelay?
    ) async throws(ZenFailure) -> PageRoute? {
        if let found, named || found.caller != nil { return .app(found) }
        if !named, let relay = try await relay() { return .relay(relay) }
        return found.map(PageRoute.app)
    }

    enum PaneRelay<Payload: ControlPayload> {
        case local
        case localPage
        case server
        case page(Payload)

        func fallback(
            _ pane: ControlAddress.Pane?,
            local: () throws(ZenFailure) -> ServerPaneVerbs,
            server: MachineServer = MachineServer.resolve()
        ) throws(ZenFailure) -> ServerPaneVerbs {
            if case .local = self { return try local() }
            if case .localPage = self {
                let verbs = try local()
                if try WebPane.find(pane, in: verbs.shown, caller: verbs.app?.caller?.pane, ownedByCaller: true) != nil
                {
                    return verbs
                }
            }
            return ServerPaneVerbs(server: server)
        }
    }

    static func relayed<Payload: ControlPayload>(
        _ pane: ControlAddress.Pane?, _ connection: ConnectionOptions,
        sending: Bool = true,
        find: () async throws(ZenFailure) -> AppRelay? = { () async throws(ZenFailure) in try await AppRelay.find() },
        answer: (AppRelay) async throws(ZenFailure) -> Result<Payload, ControlError>
    ) async throws(ZenFailure) -> PaneRelay<Payload> {
        guard pane != nil, connection.socket == nil, let relay = try await find() else { return .local }
        if !sending { return .server }
        do throws(ZenFailure) {
            switch try await answer(relay) {
            case .success(let page): return .page(page)
            case .failure(let error) where error.code == .notFound || error.code == .notShown: return .localPage
            case .failure(let error): throw ControlClient.failure(error)
            }
        } catch let failure where failure.exitCode == ZenFailure.noInstanceCode {
            return .localPage
        }
    }

    var isRelay: Bool {
        if case .relay = self { return true }
        return false
    }

    func answer<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs, expecting: Payload.Type, waitingForText: Bool = false
    ) async throws(ZenFailure) -> Result<Payload, ControlError> {
        try await answer(
            cmd, args, expecting: Payload.self, within: WebPane.replyTimeout(waitingForText: waitingForText))
    }

    func answer<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs, expecting: Payload.Type, within seconds: time_t
    ) async throws(ZenFailure) -> Result<Payload, ControlError> {
        switch self {
        case .app(var client):
            if client.caller == nil, cmd == .pageOpen || cmd == .pageNavigate {
                client = ControlClient(
                    path: client.path,
                    caller: ControlCaller(pane: nil, cwd: FileManager.default.currentDirectoryPath))
            }
            client.replyTimeout = seconds
            return try client.answer(cmd, args, expecting: Payload.self)
        case .relay(let relay):
            return try await relay.answer(cmd, args, expecting: Payload.self, within: seconds)
        }
    }

    func send<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs, expecting: Payload.Type, waitingForText: Bool = false
    ) async throws(ZenFailure) -> Payload {
        switch try await answer(cmd, args, expecting: Payload.self, waitingForText: waitingForText) {
        case .success(let answer): return answer
        case .failure(let error): throw ControlClient.failure(error)
        }
    }
}
