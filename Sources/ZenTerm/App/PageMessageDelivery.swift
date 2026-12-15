import ControlProtocol
import Foundation
import PageKit
import TerminalKit

@MainActor
enum PageMessageDelivery {
    struct ParentTarget {
        let surface: TerminalSurface
        let runsAgent: Bool
        let isBlocked: Bool
        let server: TerminalServer?
        let address: String?
    }

    static func deliver(_ json: String, from page: PageSurface, in window: WindowController?) async -> String? {
        guard let window else { return "The page is closed." }
        let windows = window.controlCoordinator.familyWindows
        let pageInfo: (token: Int, name: String?, parent: Int?)? = {
            for candidate in windows {
                if let found = candidate.pages().first(where: { $0.page.page === page }) {
                    return (found.page.token, found.page.record.name, found.page.record.parent)
                }
            }
            return nil
        }()
        return await deliver(
            json,
            page: pageInfo,
            findParent: { token in
                for candidate in windows {
                    guard let (_, pane) = candidate.pane(token: token), let surface = pane.surface else { continue }
                    let surfaceID = pane.surfaceID
                    let coordinator = candidate.attentionCoordinator
                    let isBlocked =
                        surfaceID.map {
                            coordinator.agentStates.state(of: $0) == .blocked
                                || coordinator.attention.agentWait(of: $0) == .ask
                        } ?? false
                    let server = candidate.terminalServer
                    let address = server?.address(of: surface)
                    return ParentTarget(
                        surface: surface, runsAgent: candidate.runsAgent(pane), isBlocked: isBlocked,
                        server: server, address: address)
                }
                return nil
            },
            send: { target, envelope in
                guard let server = target.server, let address = target.address else {
                    throw MissingServerTerminal()
                }
                try await server.sendMessage(envelope, to: address)
            })
    }

    static func deliver(
        _ json: String,
        page pageInfo: (token: Int, name: String?, parent: Int?)?,
        findParent: (Int) -> ParentTarget?,
        send: (ParentTarget, String) async throws -> Void
    ) async -> String? {
        guard let pageInfo else { return "The page is closed." }
        guard let parentToken = pageInfo.parent else { return "This page has no parent pane." }
        guard let parent = findParent(parentToken) else { return "The parent pane is closed." }
        guard parent.runsAgent, parent.surface.foreground?.atShell != true else {
            return "The parent pane is at a shell, not running an agent."
        }
        guard !parent.isBlocked else { return "The parent agent is waiting on the user." }
        let envelope = ZenEnvelope.wrap(json, from: pageInfo.token, named: pageInfo.name, includeReply: false)
        do {
            try await send(parent, envelope)
            return nil
        } catch TerminalServer.SendRefusal.blocked {
            return "The parent agent is waiting on the user."
        } catch is MissingServerTerminal {
            return "The parent pane has no server terminal."
        } catch {
            return error.localizedDescription
        }
    }

    private struct MissingServerTerminal: Error {}
}
