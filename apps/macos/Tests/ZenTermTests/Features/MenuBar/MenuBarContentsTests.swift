import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct MenuBarContentsTests {
    private let zenTerm = UUID()
    private let craftwork = UUID()

    @Test func agentsGroupWaitingThenWorkingThenDoneEachOldestFirst() {
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term")],
            live: (1...5).map { terminal("t\($0)", in: zenTerm, tab: "a", pane: $0) },
            reports: [
                report("t1", .done, at: 1), report("t2", .working, at: 4), report("t3", .blocked(nil), at: 5),
                report("t4", .working, at: 2), report("t5", .failed, at: 3),
            ])

        #expect(contents.agents.map(\.address) == ["t5", "t3", "t4", "t2", "t1"])
        #expect(contents.agents.map(\.group) == [.waiting, .waiting, .working, .working, .done])
    }

    @Test func anAgentThatLeftACommandRunningIsDone_unlessAnotherAgentStartedIt() {
        let left = TerminalProgramStatus(state: .working, app: "claude-code", message: "1 shell still running")
        let helper = LiveTerminal(address: "t2", cwd: "/tmp", labels: [ServerLabel.parent: "t1"])
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term")],
            live: [terminal("t1", in: zenTerm, tab: "a", pane: 1), helper],
            reports: ["t1", "t2"].map {
                MenuBarContents.Report(address: $0, status: left, group: .working, since: .distantPast)
            })

        #expect(contents.agents.map(\.address) == ["t2", "t1"])
        #expect(contents.agents.map(\.group) == [.working, .done])
    }

    @Test func anAgentWhoseTerminalEndedIsLeftOut() {
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term")],
            live: [terminal("t1", in: zenTerm, tab: "a", pane: 1)],
            reports: [report("t9", .working, at: 2)])

        #expect(contents.agents.isEmpty)
    }

    @Test func aWaitingRowAddsTheReasonTheSidebarShows() {
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term")],
            live: [
                terminal("t1", in: zenTerm, tab: "a", pane: 1), terminal("t2", in: zenTerm, tab: "a", pane: 2),
                terminal("t3", in: zenTerm, tab: "a", pane: 3),
            ],
            reports: [
                report("t1", .blocked(.permission), at: 1), report("t2", .blocked(.question), at: 2),
                report("t3", .working, at: 3),
            ])

        #expect(
            contents.agents.map(\.detail) == [
                "Zen Term · Waiting for your approval.", "Zen Term · Waiting for your answer.", "Zen Term",
            ])
    }

    @Test func anAgentOnAnotherMachine_isListed_butOnlyThisMacsWorkspacesAre() {
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term"), workspace(craftwork, named: "Craftwork")],
            live: [terminal("air/t4", in: craftwork, tab: "b", pane: 9)],
            reports: [report("air/t4", .blocked(.question), at: 1)])

        #expect(contents.agents.map(\.address) == ["air/t4"])
        #expect(contents.agents.map(\.detail) == ["Craftwork · Waiting for your answer."])
        #expect(contents.workspaces.isEmpty)
        #expect(!contents.isRunning, "Quit leaves nothing running on this Mac")
    }

    @Test func anOfflineMachinesAgent_theServerNoLongerLists_staysListed_markedWithTheMachinesState() {
        var craftworkOnAir = workspace(craftwork, named: "Craftwork")
        craftworkOnAir.tabs = [
            LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/home", terminal: "air/t4")),
                drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
        ]
        let contents = MenuBarContents(
            layout: [craftworkOnAir], live: [],
            reports: [report("air/t4", .blocked(.question), at: 1), report("box/t2", .working, at: 2)],
            machines: [
                TerminalKit.Machine(id: "1", name: "air", state: .unreachable),
                TerminalKit.Machine(id: "2", name: "box", state: .needsLogin),
            ])

        #expect(contents.agents.map(\.address) == ["air/t4", "box/t2"])
        #expect(contents.agents.map(\.detail) == ["Craftwork · Not Connected", "box · Needs Login"])
        #expect(!contents.isRunning)
    }

    @Test func aConnectedMachinesAgent_theServerNoLongerLists_hasEnded() {
        let contents = MenuBarContents(
            layout: [], live: [], reports: [report("air/t4", .working)],
            machines: [TerminalKit.Machine(id: "1", name: "air", state: .connected)])

        #expect(contents.agents.isEmpty)
    }

    @Test func anAgentIsNamedByItsReportedApp() {
        let contents = MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term")],
            live: [terminal("t1", in: zenTerm, tab: "a", pane: 7)],
            reports: [
                MenuBarContents.Report(
                    address: "t1", status: TerminalProgramStatus(state: .working, app: "claude-code"),
                    group: .working, since: Date(timeIntervalSince1970: 1))
            ])

        #expect(contents.agents.first?.name == "claude")
    }

    @Test func workspacesListOnlyThoseStillRunningInLayoutOrderWithTheirTabCount() {
        let contents = MenuBarContents(
            layout: [
                workspace(zenTerm, named: "Zen Term"), workspace(UUID(), named: "Gone"),
                workspace(craftwork, named: "Craftwork"),
            ],
            live: [
                terminal("t1", in: craftwork, tab: "x", pane: 4),
                terminal("t2", in: zenTerm, tab: "a", pane: 1), terminal("t3", in: zenTerm, tab: "a", pane: 2),
                terminal("t4", in: zenTerm, tab: "b", pane: 3),
            ],
            reports: [])

        #expect(
            contents.workspaces == [
                MenuBarContents.Workspace(title: "Zen Term", tabs: 2, pane: 1),
                MenuBarContents.Workspace(title: "Craftwork", tabs: 1, pane: 4),
            ])
        #expect(contents.isRunning)
    }

    @Test func anUnnamedWorkspaceReadsAsItsFolder() {
        let unnamed = LayoutDocument.Workspace(
            key: zenTerm, folder: "/Users/someone/Dev/cohaus", configured: false, name: nil,
            pinnedName: nil, worktree: nil, tabs: [])
        let contents = MenuBarContents(
            layout: [unnamed], live: [terminal("t1", in: zenTerm, tab: "a", pane: 1)], reports: [])

        #expect(contents.workspaces.map(\.title) == ["cohaus"])
    }

    @Test func noLiveTerminalIsNothingRunning() {
        let contents = MenuBarContents(layout: [workspace(zenTerm, named: "Zen Term")], live: [], reports: [])

        #expect(!contents.isRunning)
        #expect(contents.workspaces.isEmpty)
    }

    private func workspace(_ key: UUID, named name: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: key, folder: "/tmp", configured: true, name: name, pinnedName: nil, worktree: nil,
            tabs: [])
    }

    private func terminal(_ address: String, in workspace: UUID, tab: String, pane: Int) -> LiveTerminal {
        LiveTerminal(
            address: address, cwd: "/tmp",
            labels: [ServerLabel.workspace: workspace.uuidString, ServerLabel.tab: tab, ServerLabel.pane: "\(pane)"])
    }

    private func report(_ address: String, _ state: TerminalProgramStatus.State, at second: TimeInterval = 1)
        -> MenuBarContents.Report
    {
        let status = TerminalProgramStatus(state: state, app: nil)
        let group = MenuBarContents.Group(TerminalStatusRecord(status: status, turn: 0), turnSeen: nil)
        return MenuBarContents.Report(
            address: address, status: status, group: group ?? .working, since: Date(timeIntervalSince1970: second))
    }
}
