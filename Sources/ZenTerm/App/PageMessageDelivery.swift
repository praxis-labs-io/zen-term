import ControlProtocol
import Foundation
import PageKit
import TerminalKit
import ZenTermCore

@MainActor
enum PageMessageDelivery {
    struct ParentTarget {
        let surface: TerminalSurface
        let runsAgent: Bool
        let agentName: String?
        let isBlocked: Bool
        let server: TerminalServer?
        let address: String?
    }

    static func isBlocked(status: TerminalProgramStatus?, wait: AttentionStore.AgentWait?) -> Bool {
        if let status {
            if case .blocked = status.state { return true }
            return false
        }
        return wait == .ask
    }

    static func deliver(_ json: String, from page: PageSurface, in window: WindowController?) async -> String? {
        guard let window else { return pageDeliveryRefusalMessage(refusal: .pageClosed) }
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
                    let blocked =
                        surfaceID.map {
                            Self.isBlocked(
                                status: coordinator.agentStates.status(of: $0),
                                wait: coordinator.attention.agentWait(of: $0))
                        } ?? false
                    let agentName =
                        surfaceID.flatMap { coordinator.agentListing(for: $0)?.name } ?? surface.foreground?.name
                    let server = candidate.terminalServer
                    let address = server?.address(of: surface)
                    return ParentTarget(
                        surface: surface, runsAgent: candidate.runsAgent(pane), agentName: agentName,
                        isBlocked: blocked, server: server, address: address)
                }
                return nil
            },
            send: { target, envelope, setAside in
                guard let server = target.server, let address = target.address else {
                    throw MissingServerTerminal()
                }
                try await server.sendMessage(
                    envelope, to: address, setAside: setAside, expectedPID: target.surface.foreground?.pid)
            })
    }

    static func deliver(
        _ json: String,
        page pageInfo: (token: Int, name: String?, parent: Int?)?,
        findParent: (Int) -> ParentTarget?,
        send: (ParentTarget, String, String?) async throws -> Void
    ) async -> String? {
        let parent = pageInfo?.parent.flatMap(findParent)
        let facts = PageDeliveryFacts(
            pageShown: pageInfo != nil, parent: pageInfo?.parent.map(Int64.init), parentOpen: parent != nil,
            runsAgent: parent?.runsAgent == true, atShell: parent?.surface.foreground?.atShell == true,
            blocked: parent?.isBlocked == true)
        if let refusal = pageDeliveryRefusal(facts: facts) { return pageDeliveryRefusalMessage(refusal: refusal) }
        guard let pageInfo, let parent else { return pageDeliveryRefusalMessage(refusal: .parentClosed) }
        let envelope = ZenEnvelope.wrap(json, from: pageInfo.token, named: pageInfo.name, includeReply: false)
        let setAside = PaneSendRules.setAsideKey(text: envelope, enter: true, agent: parent.agentName)
        do {
            try await send(parent, envelope, setAside)
            return nil
        } catch TerminalServer.SendRefusal.blocked {
            return pageDeliveryRefusalMessage(refusal: .blocked)
        } catch TerminalServer.SendRefusal.atShell {
            return pageDeliveryRefusalMessage(refusal: .atShell)
        } catch is MissingServerTerminal {
            return pageDeliveryRefusalMessage(refusal: .noServerTerminal)
        } catch {
            return error.localizedDescription
        }
    }

    private struct MissingServerTerminal: Error {}
}
