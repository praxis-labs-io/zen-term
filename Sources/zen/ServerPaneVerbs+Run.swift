import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

extension ServerPaneVerbs {
    // How `zen pane run` went: its pane, the task's answer, and with a wait, how the wait ended.
    struct Ran {
        let pane: PaneRunResult
        let wait: WaitResult?
        // Whether `--focus` found no app to show the pane in.
        let unshown: Bool
        // The machine the pane runs on unshown, since it has no workspace there.
        var unplacedOn: String?
    }

    // An app answering shows the pane at once, and a refusal there ends the terminal, so nothing runs that no pane
    // shows. With no app, the terminal runs until an app next attaches and places it.
    func run(
        _ options: PaneRunPlan.Options, beside address: ControlAddress.Pane?, focus: Bool, waitSeconds: Int?,
        output: String?, launch: (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Ran {
        try await server.call { connection in
            let plan = try await planned(options, beside: address, launch: launch, on: connection)
            if case .split(let direction) = plan.placement, let app, let besideAddress = besidePane(plan) {
                _ = try app.send(
                    .paneCanSplit, ControlArgs(pane: .name(besideAddress), dir: direction), expecting: NoPayload.self)
            }
            let started = try await connection.started(plan.request)
            let address = started.terminal.address
            let waiting = waitSeconds.map { seconds in
                Task {
                    try await connection.wait(
                        on: address, output: output, fromStart: true, seconds: seconds, caller: server.caller)
                }
            }
            var placedToken: Int?
            let unplacedOn = plan.placed ? nil : plan.request.on
            do {
                if plan.placed { placedToken = try await placed(address, focus: focus, on: connection) }
                if let replacing = plan.replacing { try await close(replacing, on: connection) }
            } catch {
                waiting?.cancel()
                _ = try? await connection.kill(address)
                throw error
            }
            let firstTask = started.firstTask.map(Self.firstTask)
            let token = placedToken ?? plan.request.labels[ServerLabel.pane].flatMap(Int.init) ?? 0
            let ran = PaneRunResult(
                pane: plan.token(placedAs: placedToken), address: address, firstTask: firstTask,
                unshown: unplacedOn == nil ? nil : true)
            let unshown = focus && app == nil && unplacedOn == nil
            guard let waiting else { return Ran(pane: ran, wait: nil, unshown: unshown, unplacedOn: unplacedOn) }
            let wait = try await waiting.value
            let after = try await ServerPanes.read(connection, caller: server.caller, shown: freshlyShown())
            let answer = try await ServerWaitAnswer.pane(wait, in: after, exitText: exitText(connection))
            let saved =
                answer.reason == .exited && !options.keep
                ? (try? await connection.read(address, lines: RunOutput.savedLines + 1))
                    .flatMap { RunOutput.save($0, token: token) } : nil
            let carried = WaitResult(
                reason: answer.reason, exitCode: answer.exitCode, text: answer.text, outputFile: saved?.path,
                pane: answer.pane?.carrying(firstTask: firstTask) ?? after.listing(started.terminal))
            return Ran(pane: ran, wait: carried, unshown: unshown, unplacedOn: unplacedOn)
        }
    }

    private func planned(
        _ options: PaneRunPlan.Options, beside address: ControlAddress.Pane?,
        launch: (ServerMachineFacts?) -> PaneRunPlan.Launch, on connection: ServerConnection
    ) async throws -> PaneRunPlan {
        let file = RunTokens.file(core: connection.coreID)
        guard let tokens = RunTokens.lock(file) else { throw Self.unreserved(file) }
        defer { tokens.unlock() }
        let panes = try await ServerPanes.read(connection, caller: server.caller, shown: shown)
        var launched = launch(connection.facts)
        launched.controlSocket = app?.path
        var workspaces: [LayoutDocument.Workspace] = []
        if let name = options.machine {
            let machine = try Self.machine(named: name, in: panes.live.machines)
            launched = .on(machine)
            workspaces = try await Self.workspaces(on: name, from: connection)
        }
        var reserved = true
        let plan = try PaneRunPlan.make(
            options, target: address, in: panes, launch: launched, workspaces: workspaces
        ) { next in
            guard let token = tokens.take(atLeast: next) else {
                reserved = false
                return next
            }
            return token
        }
        guard reserved else { throw Self.unreserved(file) }
        return plan
    }

    private static func machine(named name: String, in machines: [ServerMachine]) throws(ZenFailure)
        -> ServerMachine
    {
        guard let machine = machines.first(where: { $0.name == name }) else {
            let added = machines.map(\.name).sorted()
            let listed = added.isEmpty ? "This machine has added none." : "zen machine ls lists them."
            throw ServerLayout.failure(.notFound, "No machine this one added is named \(name). \(listed)")
        }
        guard machine.state == "connected" else {
            throw ServerLayout.failure(.refused, "\(name) is not connected, so nothing can start there.")
        }
        return machine
    }

    private static func workspaces(on machine: String, from connection: ServerConnection) async throws(ZenFailure)
        -> [LayoutDocument.Workspace]
    {
        do {
            let json = try await connection.document(named: LayoutDocument.name, on: machine).json
            return try json.map { try LayoutDocument.decode($0).workspaces } ?? []
        } catch LayoutDocument.Unreadable.newer(let schema) {
            throw LayoutStore.newer(schema)
        } catch {
            throw ServerLayout.failure(.refused, "\(machine)'s layout can't be read, so zen can't place a pane there.")
        }
    }

    private static func unreserved(_ file: URL) -> ZenFailure {
        ServerLayout.failure(.failed, "zen pane run could not reserve a pane token in \(file.path).")
    }

    // The app's token for the pane, nil with no app. A program that already ended has no pane to show, which is no
    // refusal: its run still answers, and its wait answers its exit.
    private func placed(_ address: String, focus: Bool, on connection: ServerConnection) async throws -> Int? {
        guard let app else { return nil }
        do {
            return try app.send(
                .panePlace, ControlArgs(focus: focus ? true : nil, pane: .name(address)), expecting: PaneResult.self
            ).pane
        } catch {
            guard let ended = try? await connection.terminal(address), !ended.isLive else { throw error }
            return nil
        }
    }

    private func besidePane(_ plan: PaneRunPlan) -> String? {
        plan.request.labels[ServerLabel.place].flatMap { label in
            label.firstIndex(of: ":").map { String(label[label.index(after: $0)...]) }
        }
    }

    // The app closes its own panes, so its refusal over running work is the one `pane close` gives.
    private func close(_ pane: ServerTerminal, on connection: ServerConnection) async throws {
        if let app {
            _ = try app.send(.paneClose, ControlArgs(pane: .name(pane.address)), expecting: NoPayload.self)
            return
        }
        let layout = try await ServerLayout.read(connection, caller: server.caller)
        try await ServerClose.pane(pane, in: layout).run(on: connection, in: layout, force: false)
    }

    private static func firstTask(_ sent: ServerRun.FirstTask) -> FirstTask {
        guard !sent.sent else { return .delivered }
        return .held(sent.kind.flatMap(FirstTask.Reason.init(rawValue:)) ?? .notReady)
    }
}
