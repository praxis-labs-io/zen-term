import AppKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized)
@MainActor
final class SidebarAgentFoldsTests {
    private let suite = "zenterm-sidebar-agent-folds-\(UUID().uuidString)"
    private let originalFolds = SidebarFolds.shared
    private let originalAgentFolds = SidebarFolds.agents
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock())
    private let air = TerminalKit.Machine(id: "id-air", name: "air", state: .connected)

    init() {
        let defaults = UserDefaults(suiteName: suite)!
        SidebarFolds.shared = SidebarFolds(defaults: defaults)
        SidebarFolds.agents = SidebarFolds(defaults: defaults, key: "agents")
        Motion.isReduceMotionEnabled = { true }
    }

    isolated deinit {
        sidebar.shutdown()
        UserDefaults().removePersistentDomain(forName: suite)
        SidebarFolds.shared = originalFolds
        SidebarFolds.agents = originalAgentFolds
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    private func renderTwoMachines() {
        let workspaces = [1, 2].map { raw in
            WorkspaceController(
                id: WorkspaceID(raw: raw), isConfigured: true, name: "repo \(raw)",
                folder: URL(fileURLWithPath: "/tmp/zen-\(raw)"), firstTab: TabID(raw),
                machineID: raw == 2 ? "id-air" : nil)
        }
        sidebar.render(
            order: WorkspaceOrder(workspaces, machines: [air], newerLayout: []), workspaces: workspaces,
            active: nil, machines: [air], newerLayout: [])
        sidebar.renderAgents([agent(1, on: nil), agent(2, on: "id-air"), agent(3, on: "id-air")])
    }

    private func agent(_ raw: Int, on machine: String?) -> SidebarAgentItem {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: raw), state: .working, summary: "\(raw)", detail: "repo", message: nil)
        item.place = SidebarAgentItem.Place(name: "repo", order: 0, machine: machine)
        return item
    }

    private var agentSections: [SidebarMachineSection] { sidebar.view.agentMachineSectionsForTesting }
    private var walkedAgents: [Int] { sidebar.view.agentRowsForTesting.compactMap { $0.itemForTesting?.id.raw } }

    @Test func eachMachinesAgents_sitInASectionNamedForIt_thatCanFold() {
        renderTwoMachines()

        #expect(agentSections.map(\.captionForTesting) == [SidebarSectionItem.thisMacName, "air"])
        #expect(agentSections.map(\.chevronForTesting.isHidden) == [false, false])
        #expect(agentSections.map { $0.rows.count } == [1, 2])
    }

    @Test func foldingAMachinesAgents_takesThemOutOfTheWalk_remembersIt_andLeavesItsWorkspacesOpen() {
        renderTwoMachines()

        agentSections[1].chevronForTesting.onClick()

        #expect(agentSections.map(\.isFolded) == [false, true])
        #expect(walkedAgents == [1])
        #expect(SidebarFolds.agents.isFolded("id-air"))
        #expect(!SidebarFolds.shared.isFolded("id-air"))
        #expect(sidebar.view.sectionsForTesting.map(\.isFolded) == [false, false])

        agentSections[1].chevronForTesting.onClick()

        #expect(walkedAgents == [1, 2, 3])
        #expect(!SidebarFolds.agents.isFolded("id-air"))
    }

    @Test func aRememberedAgentsFold_foldsTheSectionOnRender_andAWorkspacesFoldDoesNot() {
        SidebarFolds.agents.setFolded(true, SidebarFolds.thisMac)
        SidebarFolds.shared.setFolded(true, "id-air")

        renderTwoMachines()

        #expect(agentSections.map(\.isFolded) == [true, false])
        #expect(walkedAgents == [2, 3])
    }

    @Test func aFoldedAgent_isNoFocusStop() throws {
        renderTwoMachines()
        agentSections[1].chevronForTesting.onClick()

        #expect(!sidebar.view.focusStop(.agent(SurfaceID(raw: 2))))
        #expect(sidebar.view.focusStop(.agent(SurfaceID(raw: 1))))
    }

    @Test func aFoldedMachinesAgents_showAgain_whenTheListLosesItsMachines() {
        renderTwoMachines()
        agentSections[0].chevronForTesting.onClick()
        let local = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: "repo 1", folder: URL(fileURLWithPath: "/tmp/zen-1"),
            firstTab: TabID(1), machineID: nil)

        sidebar.render(
            order: WorkspaceOrder([local], machines: [], newerLayout: []), workspaces: [local], active: nil,
            machines: [], newerLayout: [])
        sidebar.renderAgents([agent(1, on: nil)])

        #expect(agentSections.isEmpty)
        #expect(sidebar.view.agentRowsForTesting.map(\.isHidden) == [false])
    }
}
