import AppKit
import ControlProtocol
import LayoutKit
import ServerKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class ReattachAgentFloatsTests {
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
    private let reattachments = PaneReattachments()
    private lazy var launcher = PaneSurfaceLauncher(terminalServer: server, reattachments: reattachments)
    private let attention = AttentionStore()
    private let roster = AgentRoster()
    private let states = AgentStateTracker(clock: ManualClock())
    private var tabs: [TabID: TabController] = [:]

    isolated deinit {
        for tab in tabs.values { tab.shutdown(by: .agent) }
        server.close()
    }

    private func wire(_ controller: TabController, as id: TabID) {
        tabs[id] = controller
        controller.onSurfacesRegistered = { [weak self] ids in
            for surface in ids { self?.attention.register(surface, tab: id) }
        }
        controller.onSurfacesReleased = { [weak self] ids in
            for surface in ids {
                self?.attention.release(surface)
                self?.roster.drop(surface)
                self?.states.drop(surface)
            }
        }
        controller.onProgramLaunched = { [weak self] surface, command in
            guard let name = AgentRoster.agentName(launching: command, listed: []) else { return }
            self?.roster.identify(surface, name: name, source: .launch)
        }
        controller.onProgramStatus = { [weak self] surface, status in
            guard let self, self.roster.agents[surface]?.hasExited != true else { return }
            if let status {
                self.roster.identify(surface, name: status.app.map(AgentKey.listed), source: .status)
            }
            guard self.roster.contains(surface) else { return }
            self.states.noteStatus(status, of: surface)
        }
        controller.onCommandFinished = { [weak self] surface, result in
            guard let self, self.roster.agents[surface] != nil else { return }
            self.roster.markExited(surface, message: CommandResultMessage.text(for: result))
            self.attention.endAgent(surface)
            self.states.drop(surface)
            self.roster.drop(surface)
            self.reapOrphanedFloats()
        }
    }

    private func makeTab(
        as id: TabID, restoring panes: LayoutDocument.Pane? = nil, command: PaneProgram? = nil
    ) -> TabController {
        let key = UUID()
        let controller = TabController(
            key: key, initialCWD: URL(fileURLWithPath: "/tmp"), initialCommand: command, restoring: panes,
            mainPane: command == nil ? nil : 0, makeSurface: { RecordingSurface() },
            startSurface: launcher.start(labels: ["zen.tab": key.uuidString]))
        wire(controller, as: id)
        controller.start()
        return controller
    }

    private func allPanes() -> [(tab: TabID, pane: PaneHandle)] {
        tabs.flatMap { id, tab in tab.paneHandles.map { (id, $0) } }
    }

    private func reapOrphanedFloats() {
        let panes = allPanes()
        let byToken = Dictionary(uniqueKeysWithValues: panes.map { ($0.pane.token, $0.pane) })
        let floats = panes.filter { $0.pane.location == .float }.map {
            (scope: $0.tab, token: $0.pane.token, parent: $0.pane.record.parent)
        }
        let orphaned = AgentLineage.floatsOutlivingAgents(floats: floats) { token in
            guard let pane = byToken[token] else { return nil }
            let runs = pane.surfaceID.map { self.roster.live($0) != nil } ?? false
            return (pane.record.parent, runs)
        }
        for orphan in orphaned {
            _ = tabs[orphan.scope]?.close(pane: orphan.token, by: .agent)
        }
    }

    private func agentListing(for surface: SurfaceID) -> ListResult.Agent? {
        roster.agents[surface].map { agent in
            let tone = AttentionTone(wait: attention.agentWait(of: surface), working: attention.isWorking(surface))
            return ListResult.agent(
                name: agent.name, state: ListResult.agentState(tone), report: states.status(of: surface))
        }
    }

    @Test func aRestoredClosedDrawerAgentIsListed_keepsItsFloatsWhenAnotherAgentExits_andClosesThemOnItsOwnExit() throws
    {
        server.statusChanged(
            "t7",
            ServerProgramStatus(report: .init(state: "idle", app: "claude-code", message: "Waiting"), turn: 1))

        let shell = reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t1"))
        let drawer = reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t7"))
        let drawerToken = try #require(drawer.pane)
        let floatA = LayoutDocument.Float(
            pane: reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t11")))
        let floatB = LayoutDocument.Float(
            pane: reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t12")))

        let tab1 = makeTab(as: TabID(1), restoring: .leaf(shell))
        tab1.restoreDrawers(LayoutDocument.Drawers(right: drawer), view: nil)
        tab1.restoreFloats([floatA, floatB], in: NSSize(width: 900, height: 600))

        #expect(!tab1.overlayState.isRightOpen)
        let drawerHandle = try #require(tab1.paneHandles.first { $0.location == .drawer(.right) })
        let drawerSurfaceID = try #require(drawerHandle.surfaceID)
        let drawerSurface = try #require(drawerHandle.surface)
        let tab1Floats = tab1.paneHandles.filter { $0.location == .float }.map(\.token)
        #expect(tab1Floats.count == 2)
        for token in tab1Floats {
            tab1.updateRecord(pane: token) {
                $0.name = "helper"
                $0.parent = drawerToken
            }
        }
        #expect(agentListing(for: drawerSurfaceID)?.name == "claude")

        let tab2 = makeTab(as: TabID(2), command: PaneProgram(command: "claude"))
        let otherAgentPane = try #require(tab2.paneHandles.first { $0.location == .tree })
        let otherAgentSurface = try #require(otherAgentPane.surface)
        let otherFloat = tab2.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 900, height: 600))
        tab2.updateRecord(pane: otherFloat) { $0.parent = otherAgentPane.token }

        otherAgentSurface.delegate?.surface(
            otherAgentSurface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))

        #expect(!tab2.paneHandles.contains { $0.token == otherFloat })
        #expect(tab1.paneHandles.filter { $0.location == .float }.map(\.token) == tab1Floats)

        drawerSurface.delegate?.surface(
            drawerSurface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))

        #expect(agentListing(for: drawerSurfaceID) == nil)
        #expect(tab1.paneHandles.filter { $0.location == .float }.isEmpty)
    }

    @Test func anOrphanedFloatWithNoRestoredAgentClosesWhenAnotherAgentExits_whileNestedLineageStaysOpen() throws {
        server.statusChanged(
            "t8",
            ServerProgramStatus(report: .init(state: "working", app: "claude-code"), turn: 0))

        let exitedParent = reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t2"))
        let exitedParentToken = try #require(exitedParent.pane)
        let liveDrawer = reattachments.reattaching(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t8"))
        let liveDrawerToken = try #require(liveDrawer.pane)

        let tab1 = makeTab(as: TabID(1), restoring: .leaf(exitedParent))
        tab1.restoreDrawers(LayoutDocument.Drawers(right: liveDrawer), view: nil)
        let orphanedFloat = tab1.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 900, height: 600))
        tab1.updateRecord(pane: orphanedFloat) { $0.parent = exitedParentToken }
        let childFloat = tab1.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 900, height: 600))
        tab1.updateRecord(pane: childFloat) { $0.parent = liveDrawerToken }
        let grandchildFloat = tab1.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 900, height: 600))
        tab1.updateRecord(pane: grandchildFloat) { $0.parent = childFloat }

        let tab2 = makeTab(as: TabID(2), command: PaneProgram(command: "claude"))
        let exitingSurface = try #require(tab2.paneHandles.first { $0.location == .tree }?.surface)
        exitingSurface.delegate?.surface(
            exitingSurface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))

        let remaining = tab1.paneHandles.filter { $0.location == .float }.map(\.token)
        #expect(remaining == [childFloat, grandchildFloat])
    }
}
