import AppKit
import LayoutKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class FloatDockTests {
    private struct ServerDown: Error {}

    private var spawned: [RecordingSurface] = []
    private var addresses: [ObjectIdentifier: String] = [:]
    private var outlived: [String] = []
    private var restored: [String] = []
    private var released: [SurfaceID] = []
    private let attention = AttentionStore()
    private var controller: TabController?

    isolated deinit {
        controller?.shutdown(by: .agent)
    }

    private static func leaf(_ address: String) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: address))
    }

    private func address(_ surface: TerminalSurface) -> String? { addresses[ObjectIdentifier(surface)] }

    private func mountTab(_ panes: LayoutDocument.Pane, size: NSSize = NSSize(width: 1400, height: 600))
        -> TabController
    {
        let controller = TabController(
            initialCWD: nil, restoring: panes, mainPane: nil,
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startSurface: { _, _, _, _ in })
        self.controller = controller
        controller.onSurfacesRegistered = { [weak self] ids in
            for id in ids { self?.attention.register(id, tab: TabID(1)) }
        }
        controller.onSurfacesReleased = { [weak self] ids in
            self?.released += ids
            for id in ids { self?.attention.release(id) }
        }
        controller.start()
        controller.layOutUnmounted(in: NSRect(origin: .zero, size: size))
        for (surface, terminal) in zip(spawned, panes.terminals) {
            addresses[ObjectIdentifier(surface)] = terminal.terminal
        }
        return controller
    }

    private func openFloat(at address: String, in tab: TabController) throws -> Int {
        let token = tab.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 900, height: 600))
        addresses[ObjectIdentifier(try #require(spawned.last))] = address
        tab.updateRecord(pane: token) {
            $0.name = "helper"
            $0.parent = 7
        }
        return token
    }

    private func dock(
        _ token: Int, in tab: TabController, workspaceMachine: String? = nil, failing error: Error? = nil,
        restoring restoreError: Error? = nil, during call: (() -> Void)? = nil
    ) async -> FloatDock.Refusal? {
        let dock = FloatDock(
            workspaceMachine: workspaceMachine, address: { [weak self] in self?.address($0) },
            outliveParent: { [weak self] address in
                if let error { throw error }
                call?()
                self?.outlived.append(address)
            },
            endWithParent: { [weak self] address in
                if let restoreError { throw restoreError }
                self?.restored.append(address)
            })
        return await dock.dock(token, in: tab)
    }

    private func terminals(_ tab: TabController) -> [String?] {
        tab.layout(address: address).panes.terminals.map(\.terminal)
    }

    private func floats(_ tab: TabController) -> [String?] {
        tab.layout(address: address).floats.map(\.pane.terminal)
    }

    @Test func aDockedFloatJoinsTheEndOfARow_asAThirdOfIt_andOutlivesItsParent() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)
        let float = try #require(tab.paneHandles.first { $0.token == token })
        try #require(float.location == .float)
        try #require(float.closes(with: [7]), "a float closes with its parent's pane")

        #expect(await dock(token, in: tab) == nil)

        #expect(outlived == ["t9"])
        #expect(floats(tab).isEmpty)
        let panes = tab.layout(address: address).panes
        guard case .split(.vertical, let outer, .leaf(let first), let rest) = panes,
            case .split(.vertical, let inner, _, .leaf(let last)) = rest
        else {
            Issue.record("the row is not three members wide: \(panes)")
            return
        }
        #expect(first.terminal == "t1")
        #expect(last.terminal == "t9")
        #expect(abs(outer - 1.0 / 3) < 0.001)
        #expect(abs(inner - 0.5) < 0.001)
        #expect(spawned.count == 3, "no terminal starts for the docked pane")

        let docked = try #require(tab.paneHandles.first { $0.token == token }, "the pane keeps its token")
        #expect(docked.location == .tree)
        #expect(docked.record.name == "helper")
        #expect(docked.record.parent == 7, "its notes still reach its parent")
        #expect(docked.record.outlivesParent)
        #expect(!docked.closes(with: [7]), "it stays when its parent's pane closes")
        #expect(docked.surface === float.surface, "the live surface moves, and nothing reattaches")
        #expect(docked.surfaceID == float.surfaceID)
        #expect(released.isEmpty, "nothing is released, so its own children stay open")
    }

    @Test func aWaitingAgentIsStillWaiting_afterItsFloatDocks() async throws {
        let tab = mountTab(Self.leaf("t1"))
        let token = try openFloat(at: "t9", in: tab)
        let float = try #require(tab.paneHandles.first { $0.token == token }?.surfaceID)
        attention.ask(float, seen: false)
        try #require(attention.agentWait(of: float) == .ask)

        #expect(await dock(token, in: tab) == nil)

        let docked = try #require(tab.paneHandles.first { $0.token == token })
        #expect(docked.location == .tree)
        #expect(docked.surfaceID.map(attention.agentWait) == .ask)
        #expect(docked.surfaceID.map(attention.state) == .waiting)
        #expect(attention.blockedCount == 1, "the ask is counted once, on the pane and not left on the tab")
    }

    @Test func aDockedFloatJoinsTheBottomOfAColumn() async throws {
        let tab = mountTab(
            .split(axis: .horizontal, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")),
            size: NSSize(width: 900, height: 1200))
        let token = try openFloat(at: "t9", in: tab)

        #expect(await dock(token, in: tab) == nil)

        let panes = tab.layout(address: address).panes
        guard case .split(.horizontal, _, _, let rest) = panes, case .split(.horizontal, _, _, .leaf(let last)) = rest
        else {
            Issue.record("the column is not three members tall: \(panes)")
            return
        }
        #expect(last.terminal == "t9")
    }

    @Test func aServerOlderThanTheCallLeavesTheFloatAsItWas() async throws {
        let tab = mountTab(Self.leaf("t1"))
        let token = try openFloat(at: "t9", in: tab)

        let refusal = await dock(token, in: tab, failing: ParentCallUnsupported(machine: nil))

        #expect(refusal == .serverNeedsUpdate(machine: nil))
        #expect(refusal?.message.contains("Update") == true)
        #expect(await dock(token, in: tab, failing: ServerDown()) != nil)
        #expect(terminals(tab) == ["t1"])
        #expect(floats(tab) == ["t9"])
        #expect(released.isEmpty)
        let float = try #require(tab.paneHandles.first { $0.token == token })
        #expect(float.location == .float)
        #expect(!float.record.outlivesParent)
    }

    @Test func aFloatRefusedAfterTheServerAnswersEndsWithItsParentAgain() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)

        #expect(await dock(token, in: tab, during: { tab.toggleZoom() }) == .focusMode)

        #expect(restored == ["t9"])
        #expect(tab.paneHandles.first { $0.token == token }?.record.outlivesParent == false)
    }

    @Test func aFloatThatCannotBeSetBackIsRecordedAsOutlivingItsParent_andTheRefusalSaysSo() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)

        let refusal = await dock(token, in: tab, restoring: ServerDown(), during: { tab.toggleZoom() })

        #expect(refusal == .outlivesParentNow(after: .focusMode))
        #expect(refusal?.message.hasSuffix("The float now outlives its parent.") == true)
        #expect(tab.paneHandles.first { $0.token == token }?.record.outlivesParent == true)
    }

    @Test func aSetBackWhoseAnswerWasLostKeepsTheFloatFromClosingWithItsParent() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)

        let refusal = await dock(token, in: tab, restoring: ParentCallUnconfirmed(), during: { tab.toggleZoom() })

        #expect(refusal == .serverUnconfirmed)
        #expect(tab.paneHandles.first { $0.token == token }?.record.outlivesParent == true)
    }

    @Test func aDockWhoseAnswerWasLostSaysTheFloatMayOutliveItsParent() async throws {
        let tab = mountTab(Self.leaf("t1"))
        let token = try openFloat(at: "t9", in: tab)

        let refusal = await dock(token, in: tab, failing: ParentCallUnconfirmed())

        #expect(refusal == .serverUnconfirmed)
        #expect(refusal?.message.contains("may already outlive its parent") == true)
    }

    @Test func aFloatOnAnotherMachineIsRefused_beforeTheServerHearsOfIt() async throws {
        let tab = mountTab(Self.leaf("t1"))
        let token = try openFloat(at: "air/t9", in: tab)

        #expect(await dock(token, in: tab) == .otherMachine("air"))
        #expect(outlived.isEmpty)
        #expect(floats(tab) == ["air/t9"])

        #expect(await dock(token, in: tab, workspaceMachine: "air") == nil, "a float on its workspace's machine docks")
    }

    @Test func aTabWithNoRoomForAnotherPaneIsRefused_beforeTheServerHearsOfIt() async throws {
        let tab = mountTab(
            .split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")),
            size: NSSize(width: 900, height: 600))
        let token = try openFloat(at: "t9", in: tab)

        #expect(await dock(token, in: tab) == .noRoom)
        #expect(outlived.isEmpty)
        #expect(floats(tab) == ["t9"])
    }

    @Test func aTabInFocusModeIsRefused_andAFloatThatHasNotStarted_beforeTheServerHearsOfIt() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)

        tab.toggleZoom()
        try #require(tab.isZoomed)
        #expect(await dock(token, in: tab) == .focusMode)
        tab.toggleZoom()

        addresses[ObjectIdentifier(try #require(spawned.last))] = nil
        #expect(await dock(token, in: tab) == .notStarted)
        #expect(outlived.isEmpty)
        #expect(tab.paneHandles.first { $0.token == token }?.location == .float)
    }

    @Test func aTiledPaneThatHasNotStarted_doesNotStopADock() async throws {
        let tab = mountTab(.split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")))
        let token = try openFloat(at: "t9", in: tab)
        addresses[ObjectIdentifier(spawned[1])] = nil

        #expect(await dock(token, in: tab) == nil)

        #expect(spawned.count == 3, "the pane with no address is not started again")
        #expect(released.isEmpty)
    }

    @Test func onlyAFloatDocks() async throws {
        let tab = mountTab(Self.leaf("t1"))
        let tiled = try #require(tab.paneHandles.first)

        #expect(await dock(tiled.token, in: tab) == .notAgentFloat)
        #expect(await dock(-1, in: tab) == .notAgentFloat)
        #expect(outlived.isEmpty)
    }
}
