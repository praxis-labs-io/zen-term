import ControlProtocol
import Foundation
import ServerKit

extension ServerPaneVerbs {
    // How `zen pane run` went: its pane, the task's answer, and with a wait, how the wait ended.
    struct Ran {
        let pane: PaneRunResult
        let wait: WaitResult?
        // Whether `--focus` found no app to show the pane in.
        let unshown: Bool
    }

    // An app answering shows the pane at once, and a refusal there ends the terminal, so nothing runs that no pane
    // shows. With no app, the terminal runs until an app next attaches and places it.
    func run(
        _ options: PaneRunPlan.Options, beside address: ControlAddress.Pane?, focus: Bool, waitSeconds: Int?,
        output: String?, launch: (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Ran {
        try await server.call { connection in
            let panes = try await ServerPanes.read(connection, caller: server.caller, shown: shown)
            let plan = try PaneRunPlan.make(options, target: address, in: panes, launch: launch(connection.facts))
            if case .split(let direction) = plan.placement, let app, let besideAddress = besidePane(plan) {
                _ = try app.send(
                    .paneCanSplit, ControlArgs(pane: .name(besideAddress), dir: direction), expecting: NoPayload.self)
            }
            if let replacing = plan.replacing { try await close(replacing, on: connection) }
            let started = try await connection.started(plan.request)
            let address = started.terminal.address
            var token = plan.request.labels[ServerLabel.pane].flatMap(Int.init) ?? 0
            if let app {
                do {
                    token =
                        try app.send(
                            .panePlace, ControlArgs(focus: focus ? true : nil, pane: .name(address)),
                            expecting: PaneResult.self
                        ).pane
                } catch {
                    _ = try? await connection.kill(address)
                    throw error
                }
            }
            let firstTask = started.firstTask.map(Self.firstTask)
            let ran = PaneRunResult(pane: token, address: address, firstTask: firstTask)
            guard let waitSeconds else { return Ran(pane: ran, wait: nil, unshown: focus && app == nil) }
            let wait = try await connection.wait(
                on: address, output: output, fromStart: true, seconds: waitSeconds, caller: server.caller)
            let after = try await ServerPanes.read(connection, caller: server.caller, shown: freshlyShown())
            let answer = try await ServerWaitAnswer.pane(wait, in: after, exitText: exitText(connection))
            let saved =
                answer.reason == .exited && !options.keep
                ? (try? await connection.read(address, lines: RunOutput.savedLines + 1))
                    .flatMap { RunOutput.save($0, token: token) } : nil
            let carried = WaitResult(
                reason: answer.reason, exitCode: answer.exitCode, text: answer.text, outputFile: saved?.path,
                pane: answer.pane?.carrying(firstTask: firstTask) ?? after.listing(started.terminal))
            return Ran(pane: ran, wait: carried, unshown: focus && app == nil)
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
