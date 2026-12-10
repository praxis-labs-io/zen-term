import AppLog
import ControlProtocol
import Foundation
import PaneKit
import TabKit
import TerminalKit

struct PanePlace {
    let window: WindowController
    let tab: TabID
    let pane: PaneHandle
}

extension ControlResponder {
    func pane(_ address: ControlAddress.Pane?, for request: ControlRequest) -> Result<PanePlace, ControlError> {
        switch address {
        case .token(let token):
            guard let found = locate(pane: token) else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            return .success(PanePlace(window: found.window, tab: found.tab, pane: found.pane))
        case .name(let name):
            if let parent = request.caller?.pane {
                if let own = locate(paneNamed: name, startedBy: parent) {
                    return .success(PanePlace(window: own.window, tab: own.tab, pane: own.pane))
                }
                if let exit = launchedPaneExits.latestExit(named: name, startedBy: parent) {
                    return .failure(ControlError(.notFound, "Pane \(exit.token), named \(name), exited."))
                }
            }
            let found = locate(paneNamed: name)
            guard found.count < 2 else {
                return .failure(ControlError(.ambiguous, "\(found.count) panes are named \(name)."))
            }
            guard let only = found.first else {
                return .failure(ControlError(.notFound, "There is no pane named \(name)."))
            }
            return .success(PanePlace(window: only.window, tab: only.tab, pane: only.pane))
        case nil: break
        }
        return caller(request).flatMap { context in
            guard let tab = context.tab, let pane = context.pane ?? context.window.focusedPane(of: tab) else {
                return .failure(ControlError(.notFound, "No pane is open."))
            }
            return .success(PanePlace(window: context.window, tab: tab, pane: pane))
        }
    }

    func splitPane(_ request: ControlRequest) -> ControlReply {
        guard let direction = request.args.dir else {
            return .failure(ControlError(.badRequest, "pane.split needs a dir, right or down."))
        }
        return pane(request.args.pane, for: request).flatMap { place in
            let command = request.args.cmd.flatMap { $0.isEmpty ? nil : PaneProgram(command: $0) }
            return split(
                place, direction, running: command, cwd: callerFolder(as: place.pane.token, for: request),
                focus: request.args.focus == true
            )
            .map { PaneResult(pane: $0) as any ControlPayload }
        }
    }

    func split(
        _ place: PanePlace, _ direction: PaneDirection, running command: PaneProgram?, cwd: URL?, focus: Bool
    ) -> Result<Int, ControlError> {
        let token = place.pane.token
        switch place.pane.location {
        case .drawer:
            return .failure(ControlError(.badRequest, "Pane \(token) is a drawer, and a drawer does not split."))
        case .float:
            return .failure(ControlError(.badRequest, "Pane \(token) is a float, and a float does not split."))
        case .tree: break
        }
        switch place.window.splitPane(token, in: place.tab, axis: direction.axis, command: command, cwd: cwd) {
        case nil:
            return .failure(ControlError(.notFound, "There is no pane \(token)."))
        case .focusMode:
            return .failure(ControlError(.refused, "Pane \(token)'s tab is in Focus Mode. Exit Focus Mode to split."))
        case .tooSmall:
            return .failure(ControlError(.failed, "Pane \(token) is too small to split."))
        case .opened(let opened):
            if focus, let new = place.window.pane(token: opened) {
                place.window.focus(new.pane.surfaceID, in: new.tab)
                raise(place.window)
            }
            return .success(opened)
        }
    }

    func focusPane(_ request: ControlRequest) -> ControlReply {
        pane(request.args.pane, for: request).map { place in
            place.window.focus(place.pane.surfaceID, in: place.tab)
            raise(place.window)
            return NoPayload()
        }
    }

    func closePane(_ request: ControlRequest) -> ControlReply {
        pane(request.args.pane, for: request).flatMap { place in
            let token = place.pane.token
            if place.pane.drawer != nil {
                return .failure(ControlError(.badRequest, "Pane \(token) is a drawer, which pane.close leaves open."))
            }
            let byParent = request.caller?.pane.map { $0 == place.pane.record.parent } ?? false
            guard let stakes = place.window.closeStakes(pane: place.pane, in: place.tab, closedByItsParent: byParent)
            else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            if stakes.needsForce, request.args.force != true {
                return .failure(stakes.refusal(closing: "pane \(token)"))
            }
            place.window.removePane(token, in: place.tab)
            return .success(NoPayload())
        }
    }

    func pastes(_ text: String, from sender: Int?, into place: PanePlace) -> [String] {
        guard place.window.runsAgent(place.pane) else { return [text] }
        return AgentPaste.pieces(
            of: envelope(text, from: sender, into: place), rows: place.pane.surface.cellMetrics?.rows)
    }

    // An agent reads a bare paste as its user typing, so another agent's message says who sent it and how to answer.
    private func envelope(_ text: String, from sender: Int?, into place: PanePlace) -> String {
        guard let sender, sender != place.pane.token, place.window.runsAgent(place.pane),
            !PaneSendRules.isSlashCommand(text)
        else { return text }
        return ZenEnvelope.wrap(text, from: sender, named: locate(pane: sender)?.pane.record.name)
    }

    static func outputProblem(_ output: String?) -> ControlError? {
        if output?.isEmpty == true { return ControlError(.badRequest, "output must not be empty.") }
        if output?.contains(where: \.isNewline) == true {
            return ControlError(.badRequest, "output matches within one line, so it takes no newline.")
        }
        return nil
    }

    static func waitTimeout(_ request: ControlRequest) -> Result<Int, ControlError> {
        let timeout = request.args.timeout ?? ControlWire.defaultPaneWait
        guard timeout >= 1 else { return .failure(ControlError(.badRequest, "timeout must be at least 1 second.")) }
        return .success(min(timeout, ControlWire.longestPaneWait))
    }

    // A longer timeout holds the longest wait instead of refusing the call, so the command it carries still runs.
    static func reportingCappedTimeout(
        of request: ControlRequest, _ reply: @escaping (ControlReply) -> Void
    ) -> (ControlReply) -> Void {
        guard let asked = request.args.timeout, asked > ControlWire.longestPaneWait else { return reply }
        return { answer in
            guard case .success(let result as WaitResult) = answer else { return reply(answer) }
            reply(.success(result.capped(at: ControlWire.longestPaneWait)))
        }
    }

    func hold(
        waitOn place: PanePlace, output: String?, timeout: Int, hangup: ControlHangup,
        reply: @escaping (ControlReply) -> Void
    ) {
        let answered: (PaneWait.Answer) -> Void = {
            reply(
                .success(
                    WaitResult(
                        reason: $0.reason, exitCode: $0.exitCode, text: $0.text, outputFile: $0.outputFile?.path,
                        pane: $0.pane)))
        }
        guard let wait = PaneWait(watched(place), output: output, reply: answered) else {
            return reply(.failure(ControlError(.notFound, "There is no pane \(place.pane.token).")))
        }
        paneWaits.hold(wait, timeout: TimeInterval(timeout), hangup: hangup)
    }

    private func watched(_ place: PanePlace) -> PaneWait.Watched {
        let token = place.pane.token
        return PaneWait.Watched(
            token: token, surfaceID: place.pane.surfaceID, surface: place.pane.surface,
            closesOnExit: place.pane.record.closesOnExit,
            pane: { [self] in locate(pane: token).map { $0.window.listing(of: $0.pane, in: $0.tab) } },
            exit: { [self] in launchedExit(of: token) })
    }

    func launchedExit(of token: Int) -> LaunchedPaneExit? { launchedPaneExits.exit(of: token) }

    static func exited(_ exit: LaunchedPaneExit) -> WaitResult {
        WaitResult(
            reason: .exited, exitCode: exit.exitCode, text: exit.lastLines, outputFile: exit.outputFile?.path,
            pane: exit.pane ?? closedPane(exit))
    }

    private static func closedPane(_ exit: LaunchedPaneExit) -> ListResult.Pane {
        ListResult.Pane(
            token: exit.token, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, name: exit.record.name,
            parent: exit.record.parent, firstTask: exit.record.firstTask)
    }

}
