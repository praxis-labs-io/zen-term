import ControlProtocol
import Foundation
import ServerKit

// zen's pane verbs, run on this machine's server with or without an app.
struct ServerPaneVerbs {
    let server: MachineServer
    var app: ControlClient?
    var shown: ViewResult?

    // With an app answering, the server is the one its view names, so `--socket` picks the instance and the view's
    // panes carry that server's addresses. The shell's terminal is the caller only on its own instance's server.
    static func showing(
        _ connection: ConnectionOptions, environment: [String: String] = ProcessInfo.processInfo.environment,
        sockets: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> ServerPaneVerbs {
        let here = MachineServer.resolve(environment: environment)
        guard let (client, view) = try VerbRoute.app(connection, on: here, environment: environment, sockets: sockets)
        else {
            return ServerPaneVerbs(server: here)
        }
        let shown: ViewResult?
        do throws(ZenFailure) {
            if let view {
                shown = try view.get()
            } else {
                shown = try client.send(.view, expecting: ViewResult.self)
            }
        } catch  where connection.socket == nil {
            shown = nil
        }
        let server = shown?.server.map {
            MachineServer(
                endpoint: MachineServer.serving($0).endpoint,
                caller: client.caller != nil || ConnectionOptions.isSession(here.endpoint.session, of: $0)
                    ? here.caller : nil)
        }
        return ServerPaneVerbs(server: server ?? here, app: client, shown: shown)
    }

    func get(_ address: ControlAddress.Pane?) async throws(ZenFailure) -> ListResult.Pane {
        try await server.call { connection in
            let panes = try await ServerPanes.read(
                connection, caller: server.caller, shown: shown, reaching: address)
            return panes.listing(try panes.pane(address))
        }
    }

    func read(_ address: ControlAddress.Pane?, lines: Int?, sinceTask: Bool) async throws(ZenFailure) -> PaneText {
        try await server.call { connection in
            let terminal = try await pane(address, on: connection)
            if sinceTask {
                let read = try await connection.readSinceTask(terminal.address)
                return PaneText(text: read.text, truncated: read.truncated ? true : nil)
            }
            return PaneText(
                text: try await Self.lastLines(lines) { try await connection.read(terminal.address, lines: $0) })
        }
    }

    // The server counts blank rows, so a full-screen read short of `lines` rows with text asks further back until
    // nothing more comes.
    static func lastLines(
        _ lines: Int?, read: (Int) async throws -> (text: String, fullScreen: Bool)
    ) async throws -> String {
        guard let lines else { return ServerWaitAnswer.lastLines(try await read(0).text, count: Int.max) }
        var (text, fullScreen) = try await read(lines)
        var asked = lines
        while fullScreen, ServerWaitAnswer.rowsWithText(text) < lines {
            asked *= 2
            let further = try await read(asked).text
            guard further.count > text.count else { break }
            text = further
        }
        return ServerWaitAnswer.lastLines(text, count: lines, countingBlank: !fullScreen)
    }

    // A send queued for a person answers `queued`; a send that waits answers how the turn it started ended.
    func send(
        _ text: String, to address: ControlAddress.Pane?, enter: Bool, force: Bool, waitSeconds: Int?
    ) async throws(ZenFailure) -> (queued: Bool, wait: WaitResult?) {
        if ZenEnvelope.carriesTag(text) {
            throw ServerLayout.failure(
                .badRequest, "pane.send text cannot contain a <zen or </zen tag, which marks who sent a message.")
        }
        return try await server.call { connection in
            let terminal = try await pane(address, on: connection)
            var request = TerminalSendRequest(text: text, enter: enter)
            let caller = try await callerTerminal(connection)
            request.force = force && Self.mayForce(into: terminal, from: caller)
            request.queue = true
            request.setAside = PaneSendRules.setAsideKey(text: text, enter: enter, agent: Self.agent(of: terminal))
            request.caller = server.caller
            request.waitSeconds = waitSeconds
            let sent = try await refusingBlocked(
                terminal, startedOn: connection.coreID, nothing: "sent", forced: force
            ) {
                try await connection.send(request, to: terminal.address)
            }
            guard let wait = sent.wait else { return (sent.queued, nil) }
            let panes = try await ServerPanes.read(
                connection, caller: server.caller, shown: freshlyShown(), reaching: address)
            return (sent.queued, try await ServerWaitAnswer.pane(wait, in: panes, exitText: exitText(connection)))
        }
    }

    func press(_ keys: [PaneKey], in address: ControlAddress.Pane?, force: Bool) async throws(ZenFailure) {
        try await server.call { connection in
            let terminal = try await pane(address, on: connection)
            let caller = try await callerTerminal(connection)
            let mayForce = Self.mayForce(into: terminal, from: caller)
            try await refusingBlocked(
                terminal, startedOn: connection.coreID, nothing: "pressed", forced: force
            ) {
                try await connection.press(
                    keys.map(\.serverName), in: terminal.address, force: force && mayForce, caller: server.caller)
            }
        }
    }

    // An agent the app knows that reports no status gets Escape, which the server sends only to one that reports.
    func interrupt(_ address: ControlAddress.Pane?) async throws(ZenFailure) {
        try await server.call { connection in
            let panes = try await ServerPanes.read(
                connection, caller: server.caller, shown: shown, reaching: address)
            let terminal = try panes.pane(address)
            if terminal.status == nil, panes.listing(terminal).agent != nil {
                try await connection.press(["esc"], in: terminal.address, force: false, caller: server.caller)
            } else {
                try await connection.interrupt(terminal.address, caller: server.caller)
            }
        }
    }

    func wait(on address: ControlAddress.Pane?, output: String?, seconds: Int) async throws(ZenFailure) -> WaitResult {
        try await server.call { connection in
            let terminal = try await pane(address, on: connection)
            let wait = try await connection.wait(
                on: terminal.address, output: output, anyMessage: try await callerReadsBetweenCommands(connection),
                seconds: seconds, caller: server.caller)
            let panes = try await ServerPanes.read(
                connection, caller: server.caller, shown: freshlyShown(), reaching: address)
            return try await ServerWaitAnswer.pane(wait, in: panes, exitText: exitText(connection))
        }
    }

    func wait(onChildren mode: WaitChildren, seconds: Int) async throws(ZenFailure) -> WaitResult {
        guard let caller = server.caller else {
            throw ServerLayout.failure(.badRequest, "pane.wait waits on children from a pane.")
        }
        return try await server.call { connection in
            let wait = try await connection.wait(on: nil, children: mode.rawValue, seconds: seconds, caller: caller)
            let panes = try await ServerPanes.read(connection, caller: caller, shown: freshlyShown())
            return try await ServerWaitAnswer.children(wait, mode, in: panes, exitText: exitText(connection))
        }
    }

    // Pi reads a message only once the command it runs has ended, so a wait it holds must end for one from any pane.
    func callerReadsBetweenCommands(_ connection: ServerConnection) async throws -> Bool {
        try await callerTerminal(connection).map(Self.readsBetweenCommands) ?? false
    }

    private func callerTerminal(_ connection: ServerConnection) async throws -> ServerTerminal? {
        guard let caller = server.caller else { return nil }
        do {
            return try await connection.terminal(caller)
        } catch ServerError.refused(kind: "not_found", _, _) {
            return nil
        }
    }

    // An agent can pass `--force` itself, or from a pane it starts, so from either it reaches only a question.
    static func mayForce(into terminal: ServerTerminal, from caller: ServerTerminal?) -> Bool {
        guard let caller, caller.parent != nil || runsAgent(caller) else { return true }
        return terminal.status?.kind == "question"
    }

    private static func runsAgent(_ terminal: ServerTerminal) -> Bool {
        let program = terminal.foreground.flatMap {
            ListResult.Process.named(pid: $0.pid, name: $0.name, argv: $0.argv)?.program
        }
        return terminal.status != nil || AgentKey.of(program) != nil
    }

    static func readsBetweenCommands(_ terminal: ServerTerminal) -> Bool { agent(of: terminal) == "pi" }

    // A wait's panes as the app shows them once it answers, not as they were when it began.
    func freshlyShown() -> ViewResult? {
        try? app?.send(.view, expecting: ViewResult.self)
    }

    private func pane(_ address: ControlAddress.Pane?, on connection: ServerConnection) async throws -> ServerTerminal {
        try await ServerPanes.read(connection, caller: server.caller, shown: shown, reaching: address).pane(address)
    }

    func exitText(_ connection: ServerConnection) -> (String) async throws -> String {
        { address in
            ServerWaitAnswer.lastLines(
                try await connection.read(address, lines: ControlWire.exitLines).text, count: ControlWire.exitLines)
        }
    }

    // Input would answer the prompt, which is the user's, except a helper's question about the task its parent set.
    private func refusingBlocked<Answer>(
        _ terminal: ServerTerminal, startedOn core: String?, nothing done: String, forced: Bool,
        _ work: () async throws -> Answer
    ) async throws -> Answer {
        do {
            return try await work()
        } catch ServerError.refused(kind: "blocked", _, _) {
            let waitsOn = terminal.status?.kind.map { " for \($0)" } ?? ""
            throw ServerLayout.failure(
                .refused,
                "Pane \(PaneListing.pane(of: terminal, startedOn: core).argument)'s agent is waiting on the user\(waitsOn), and that "
                    + "decision is the user's. Nothing was \(done)."
                    + (forced ? " --force can't answer it from an agent's pane. Tell the user what it asks." : ""))
        }
    }

    private static func agent(of terminal: ServerTerminal) -> String? {
        [terminal.status?.app, terminal.foreground?.name].compactMap { $0 }.first { !$0.isEmpty }
    }
}
