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
        // The machine the pane runs on unshown, since it has no folder to open a workspace at there.
        var unplacedOn: String?
        // Whether the wait was given up, its program ended and the pane left at a shell.
        var leftAtShell = false
    }

    // An app answering shows the pane at once, and a refusal there ends the terminal, so nothing runs that no pane
    // shows. With no app, the terminal runs until an app next attaches and places it.
    func run(
        _ options: PaneRunPlan.Options, beside address: ControlAddress.Pane?, focus: Bool, waitSeconds: Int?,
        output: String?, targetOnly: Bool, launch: (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Ran {
        try await server.call { connection in
            let plan = try await planned(options, beside: address, launch: launch, on: connection)
            if case .split(let direction) = plan.placement, let app, let besideAddress = besidePane(plan) {
                _ = try app.send(
                    .paneCanSplit, ControlArgs(pane: .name(besideAddress), dir: direction), expecting: NoPayload.self)
            }
            let anyMessage = waitSeconds == nil || targetOnly ? false : try await callerReadsBetweenCommands(connection)
            let started = try await connection.run(plan.request)
            let address = started.address
            let waiting = waitSeconds.map { seconds in
                Task {
                    let wait = { (seconds: Int) in
                        try await connection.wait(
                            on: address, output: output, fromStart: true, anyMessage: anyMessage, seconds: seconds,
                            caller: server.caller)
                    }
                    guard options.keep, output == nil else { return KeptRunWait.answered(try await wait(seconds)) }
                    return try await KeptRunWait.run(
                        seconds: seconds,
                        isAtShell: { try await connection.terminal(address).foreground?.shell == true }, wait: wait)
                }
            }
            var placedToken: Int?
            let unplacedOn = plan.placed ? nil : plan.request.on
            do {
                if plan.placed { placedToken = try await placed(address, focus: focus, on: connection) }
                if let replacing = plan.replacing { try await close(replacing, on: connection) }
            } catch {
                waiting?.cancel()
                _ = try? await connection.kill(address, caller: server.caller, byUser: false)
                throw error
            }
            let firstTask = started.firstTask.map(FirstTask.init)
            let token = placedToken ?? plan.request.labels[ServerLabel.pane].flatMap(Int.init) ?? 0
            let ran = PaneRunResult(
                pane: plan.token(placedAs: placedToken), address: address, firstTask: firstTask,
                unshown: unplacedOn == nil ? nil : true)
            let unshown = focus && app == nil && unplacedOn == nil
            guard let waiting else { return Ran(pane: ran, wait: nil, unshown: unshown, unplacedOn: unplacedOn) }
            guard case .answered(let wait) = try await waiting.value else {
                return Ran(pane: ran, wait: nil, unshown: unshown, unplacedOn: unplacedOn, leftAtShell: true)
            }
            let after = try await ServerPanes.read(connection, caller: server.caller, shown: freshlyShown())
            let answer = try await ServerWaitAnswer.pane(wait, in: after, exitText: exitText(connection))
            let saved =
                answer.reason == .exited && !options.keep
                ? (try? await connection.read(address, lines: RunOutput.savedLines + 1).text)
                    .flatMap { RunOutput.save($0, token: token) } : nil
            let carried = WaitResult(
                reason: answer.reason, exitCode: answer.exitCode, text: answer.text, outputFile: saved?.path,
                endedByUser: answer.endedByUser, from: answer.from, fromName: answer.fromName,
                pane: answer.pane.map { $0.carrying(firstTask: Self.firstTask(firstTask, now: $0.firstTask)) }
                    ?? after.listing(started))
            return Ran(pane: ran, wait: carried, unshown: unshown, unplacedOn: unplacedOn)
        }
    }

    private func planned(
        _ options: PaneRunPlan.Options, beside address: ControlAddress.Pane?,
        launch: (ServerMachineFacts?) -> PaneRunPlan.Launch, on connection: ServerConnection
    ) async throws -> PaneRunPlan {
        let panes = try await ServerPanes.read(connection, caller: server.caller, shown: shown)
        var launched = launch(connection.facts)
        launched.controlSocket = app?.path
        var workspaces: [LayoutDocument.Workspace] = []
        if let name = options.machine {
            let machine = try Self.machine(named: name, in: panes.live.machines)
            launched = .on(machine)
            workspaces = try await ServerLayout.document(on: name, from: connection)?.workspaces ?? []
        }
        return try RunTokens.reserving(core: connection.coreID) { token in
            try PaneRunPlan.make(
                options, target: address, in: panes, launch: launched, workspaces: workspaces, token: token)
        }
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

    // The app's token for the pane, nil with no app. A program that already ended has no pane to show, which is no
    // refusal: its run still answers, and its wait answers its exit. Another machine's terminal keeps running on a
    // refusal, since an app places it by its labels once that machine's layout reaches it.
    func placed(_ address: String, focus: Bool, on connection: ServerConnection) async throws -> Int? {
        guard let app else { return nil }
        do {
            return try app.send(
                .panePlace, ControlArgs(focus: focus ? true : nil, pane: .name(address)), expecting: PaneResult.self
            ).pane
        } catch {
            if TerminalAddress.machine(of: address) != nil { return nil }
            guard let ended = try? await connection.terminal(address), !ended.isLive else { throw error }
            return nil
        }
    }

    private func besidePane(_ plan: PaneRunPlan) -> String? {
        plan.request.labels[ServerLabel.place].flatMap { label in
            label.firstIndex(of: ":").map { String(label[label.index(after: $0)...]) }
        }
    }

    // The app closes its own panes, so its refusal over running work is the one `pane close` gives. A pane on another
    // machine may run unshown here, so the server closes it.
    private func close(_ pane: ServerTerminal, on connection: ServerConnection) async throws {
        guard let app, TerminalAddress.machine(of: pane.address) == nil else {
            let layout = try await ServerLayout.read(connection, caller: server.caller, offline: true)
            return try await ServerClose.pane(pane, in: layout).run(on: connection, in: layout, force: false)
        }
        let layout = try? await ServerLayout.read(connection, caller: server.caller, documents: false)
        try await AppClose.plan(.name(pane.address), in: layout, shownIn: shown).run(
            close: { pane, dryRun in
                let args = ControlArgs(pane: pane, dryRun: dryRun ? true : nil)
                _ = try app.send(.paneClose, args, expecting: NoPayload.self)
            },
            kill: { _ = try await connection.kill($0, caller: server.caller, byUser: false) },
            shows: { try app.send(.view, expecting: ViewResult.self).pane(address: $0) != nil })
    }

    // The task may go in or be given up during the wait. While it is still kept, the run's answer has the prompt.
    static func firstTask(_ ran: FirstTask?, now: FirstTask?) -> FirstTask? {
        now == nil || now?.kept == true ? ran : now
    }
}

extension FirstTask {
    init(_ task: ServerTerminal.FirstTask) {
        guard !task.sent else {
            self = .delivered
            return
        }
        let kept = task.kept == true
        self.init(
            sent: false, reason: task.kind.flatMap(Reason.init(rawValue:)) ?? .notReady, kept: kept ? true : nil,
            why: kept ? nil : task.reason, text: task.text)
    }
}
