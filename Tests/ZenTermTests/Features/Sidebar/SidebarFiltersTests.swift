import AppKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class SidebarFiltersTests {
    private let configRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-sidebar-filters-\(UUID().uuidString)", isDirectory: true)
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock())
    private let air = TerminalKit.Machine(id: "id-air", name: "air", state: .connected)
    private let originalConfig = GeneralConfig.current
    private let originalTheme = Theme.current
    private let originalFontSize = SessionFontSize.points

    init() throws {
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = configRoot
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    isolated deinit {
        sidebar.shutdown()
        ConfigLoader.defaultRootOverrideForTesting = nil
        GeneralConfig.setCurrentForTesting(originalConfig)
        Theme.setCurrentForTesting(originalTheme)
        var seed = GeneralConfig.builtIn
        seed.fontSize = originalFontSize
        SessionFontSize.seed(from: seed)
        try? FileManager.default.removeItem(at: configRoot)
    }

    private static func workspace(_ raw: Int, on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: true, name: "repo \(raw)",
            folder: URL(fileURLWithPath: "/tmp/zen-\(raw)"), firstTab: TabID(raw),
            machineID: machine.map { "id-\($0)" })
    }

    private func renderTwoMachines() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])
    }

    private func render(_ workspaces: [WorkspaceController], machines: [TerminalKit.Machine]) {
        sidebar.render(
            order: WorkspaceOrder(workspaces, machines: machines, newerLayout: []), workspaces: workspaces,
            active: nil, machines: machines, newerLayout: [])
    }

    private func agent(
        _ raw: Int, _ state: AttentionTone, on machine: String? = nil, role: SidebarAgentItem.Role = .agent,
        order: Int = 0
    ) -> SidebarAgentItem {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: raw), state: state, summary: "\(raw)", detail: "repo", message: nil)
        item.place = SidebarAgentItem.Place(name: "repo", order: order, machine: machine)
        item.role = role
        item.level = role == .agent ? 0 : 1
        return item
    }

    private static let nothingShown = "No agents match the filter."

    private var notes: [String] {
        func labels(in view: NSView) -> [EmptyStateLabel] {
            view.subviews.flatMap { [$0 as? EmptyStateLabel].compactMap(\.self) + labels(in: $0) }
        }
        return labels(in: sidebar.view).map(\.stringValue).filter { !$0.isEmpty }
    }

    private var sections: [SidebarMachineSection] { sidebar.view.sectionsForTesting }
    private var listedAgents: [Int] { sidebar.view.agentRowsForTesting.compactMap { $0.itemForTesting?.id.raw } }

    @Test func uncheckingAMachine_hidesItsSection_andItsAgents() {
        renderTwoMachines()
        sidebar.renderAgents([agent(1, .working), agent(2, .working, on: "id-air")])

        sidebar.toggleMachine(at: 1)

        #expect(sections.map(\.machine) == [nil])
        #expect(listedAgents == [1])
        #expect(sidebar.view.machineFilter.button.isActive)
        #expect(!sidebar.view.agentFilter.button.isActive)
        #expect(!sidebar.view.machineFilter.button.isHidden, "the filter stays to show the machine again")

        sidebar.toggleMachine(at: 1)

        #expect(sections.map(\.machine) == [nil, "id-air"])
        #expect(listedAgents == [1, 2])
        #expect(!sidebar.view.machineFilter.button.isActive)
    }

    @Test func togglingAMachine_tellsTheWindowToRebuildItsOrder() {
        renderTwoMachines()
        var changes = 0
        sidebar.onMachineFilterChanged = { changes += 1 }

        sidebar.toggleMachine(at: 1)

        #expect(changes == 1)
        #expect(sidebar.hiddenMachines == ["id-air"])
    }

    @Test func aWorkspaceBecomingActiveOnAHiddenMachine_showsThatMachineAgain() {
        renderTwoMachines()
        sidebar.toggleMachine(at: 1)

        sidebar.showMachine("id-air")
        renderTwoMachines()

        #expect(sidebar.hiddenMachines.isEmpty)
        #expect(sections.map(\.machine) == [nil, "id-air"])
    }

    @Test func aHelperOnAnotherMachine_hidesWithItsAgentsMachine() {
        renderTwoMachines()
        sidebar.renderAgents([
            agent(1, .working, on: "id-air"), agent(2, .working, role: .helper), agent(3, .working, order: 1),
        ])

        sidebar.toggleMachine(at: 1)

        #expect(listedAgents == [3])
    }

    @Test func aHelperWhoseAgentAStateHides_staysInItsAgentsMachine_whenItsOwnMachineIsHidden() {
        renderTwoMachines()
        sidebar.renderAgents([agent(1, .done), agent(2, .working, on: "id-air", role: .helper)])

        sidebar.toggleMachine(at: 1)
        sidebar.toggleAgentFilter(at: 1)

        #expect(listedAgents == [2])
        #expect(sidebar.view.agentMachineSectionsForTesting.map(\.machine) == [nil])
    }

    @Test func aMachineThatHidesEveryAgent_saysSo_andKeepsTheAgentsFilter() {
        renderTwoMachines()
        sidebar.renderAgents([agent(1, .working, on: "id-air")])

        sidebar.toggleMachine(at: 1)

        #expect(listedAgents.isEmpty)
        #expect(notes.contains(Self.nothingShown))
        #expect(!sidebar.view.agentFilter.button.isHidden)
    }

    @Test func aMachineThatLeaves_takesItsCheckWithIt() {
        let book = TerminalKit.Machine(id: "id-book", name: "book", state: .connected)
        let three = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "book")]
        render(three, machines: [air, book])
        sidebar.renderAgents([agent(1, .working), agent(2, .working, on: "id-air")])
        sidebar.toggleMachine(at: 1)
        #expect(listedAgents == [1])

        render([Self.workspace(1, on: nil), Self.workspace(3, on: "book")], machines: [book])
        render(three, machines: [air, book])

        #expect(listedAgents == [1, 2])
    }

    private static let groupByMachineRow = AttentionTone.allCases.count + 1

    private var agentDetails: [String] { sidebar.view.agentRowsForTesting.compactMap { $0.itemForTesting?.detail } }

    @Test func groupByMachineOff_listsEveryAgentInUrgencyOrder_andNamesItsMachine() {
        renderTwoMachines()
        sidebar.renderAgents([
            agent(1, .blocked, on: "id-air"), agent(2, .working, role: .helper), agent(3, .working),
        ])
        #expect(listedAgents == [3, 1, 2])

        sidebar.toggleAgentFilter(at: Self.groupByMachineRow)

        #expect(listedAgents == [1, 2, 3])
        #expect(sidebar.view.agentMachineSectionsForTesting.isEmpty)
        #expect(agentDetails == ["repo · air", "repo", "repo · \(SidebarSectionItem.thisMacName)"])

        sidebar.toggleAgentFilter(at: Self.groupByMachineRow)

        #expect(listedAgents == [3, 1, 2])
        #expect(agentDetails == ["repo", "repo", "repo"])
    }

    @Test func groupByMachineOff_stillHidesAMachineTheWorkspacesFilterHides() {
        renderTwoMachines()
        sidebar.renderAgents([agent(1, .blocked, on: "id-air"), agent(2, .working)])

        sidebar.toggleAgentFilter(at: Self.groupByMachineRow)
        sidebar.toggleMachine(at: 1)

        #expect(listedAgents == [2])
    }

    @Test func aMachineListLeftWithEveryMachineUnchecked_showsThemAll() {
        renderTwoMachines()
        sidebar.toggleMachine(at: 0)

        render([Self.workspace(1, on: nil)], machines: [])

        #expect(sections.map(\.machine) == [nil])
        #expect(sections.first?.rows.count == 1)
    }

    @Test func anOpenMachineList_closesWhenItsMachinesChange() async throws {
        try await withBareWindow { window in
            let view = sidebar.view
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            window.contentView?.addSubview(view)
            renderTwoMachines()
            window.layoutIfNeeded()
            try sendClick(to: view.machineFilter.button)
            #expect(view.machineFilter.rowsForTesting.count == 2)

            let book = TerminalKit.Machine(id: "id-book", name: "book", state: .connected)
            render(
                [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "book")],
                machines: [air, book])

            #expect(view.machineFilter.rowsForTesting.isEmpty)
        }
    }

    @Test func anAgentAFilterBringsBack_isStillMarkedShown() throws {
        sidebar.renderAgents([agent(1, .working), agent(2, .blocked)])
        sidebar.markShownAgent(SurfaceID(raw: 1))

        sidebar.toggleAgentFilter(at: 0)
        sidebar.toggleAgentFilter(at: 0)

        let row = try #require(sidebar.view.agentRowsForTesting.first { $0.itemForTesting?.id.raw == 1 })
        #expect(row.isShown)
    }

    @Test func anOpenAgentsList_closesWhenTheLastAgentLeaves() async throws {
        try await withBareWindow { window in
            let view = sidebar.view
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            window.contentView?.addSubview(view)
            sidebar.renderAgents([agent(1, .working)])
            window.layoutIfNeeded()
            try sendClick(to: view.agentFilter.button)
            #expect(view.agentFilter.rowsForTesting.count == 5)

            sidebar.renderAgents([])

            #expect(view.agentFilter.rowsForTesting.isEmpty)
        }
    }

    @Test func theLastMachineShown_cannotBeUnchecked() {
        renderTwoMachines()

        sidebar.toggleMachine(at: 1)
        sidebar.toggleMachine(at: 0)

        #expect(sections.map(\.machine) == [nil])
    }

    @Test func uncheckingAState_hidesItsAgents() {
        sidebar.renderAgents([agent(1, .working), agent(2, .blocked), agent(3, .done), agent(4, .idle)])

        sidebar.toggleAgentFilter(at: 2)
        #expect(listedAgents == [2, 3, 4])
        #expect(sidebar.view.agentFilter.button.isActive)

        sidebar.toggleAgentFilter(at: 0)
        sidebar.toggleAgentFilter(at: 3)
        #expect(listedAgents == [3])

        sidebar.toggleAgentFilter(at: 2)
        #expect(listedAgents == [1, 3])
    }

    @Test func aFilterThatHidesEveryAgent_saysSo() {
        sidebar.renderAgents([agent(1, .working), agent(2, .blocked)])
        #expect(!notes.contains(Self.nothingShown))

        sidebar.toggleAgentFilter(at: 0)
        sidebar.toggleAgentFilter(at: 2)

        #expect(listedAgents.isEmpty)
        #expect(notes.contains(Self.nothingShown))
    }

    @Test func agentProcesses_writesTheSettingAndReloadsIt_soEachClickFlipsIt() throws {
        sidebar.renderAgents([agent(1, .working), agent(2, .working, role: .process)])
        #expect(listedAgents == [1, 2])

        sidebar.toggleAgentFilter(at: 4)

        #expect(listedAgents == [1])
        #expect(!GeneralConfig.current.agentProcesses)
        let written = try String(contentsOf: configRoot.appendingPathComponent("config"), encoding: .utf8)
        #expect(written.contains("agent-processes = false"))

        sidebar.toggleAgentFilter(at: 4)

        #expect(listedAgents == [1, 2])
        #expect(GeneralConfig.current.agentProcesses)
    }

    @Test func pressingTheMachineFilter_opensItsList_andARowHidesItsMachine() async throws {
        try await withBareWindow { window in
            let view = sidebar.view
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            window.contentView?.addSubview(view)
            renderTwoMachines()
            window.layoutIfNeeded()

            try sendClick(to: view.machineFilter.button)
            let air = try #require(view.machineFilter.rowsForTesting.last)
            #expect(air.isAccessibilitySelected(), "a checked row reads as selected")
            try sendClick(to: air)

            #expect(sections.map(\.machine) == [nil])
            #expect(!air.isAccessibilitySelected())
            view.machineFilter.close()
        }
    }

    @Test func pressingTheAgentFilter_opensItsList_andARowFiltersTheAgents() async throws {
        try await withBareWindow { window in
            let view = sidebar.view
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            window.contentView?.addSubview(view)
            renderTwoMachines()
            sidebar.renderAgents([agent(1, .working), agent(2, .blocked), agent(3, .blocked, on: "id-air")])
            window.layoutIfNeeded()

            try sendClick(to: view.agentFilter.button)
            let rows = view.agentFilter.rowsForTesting
            #expect(
                rows.map(\.title) == ["Waiting", "Done", "Working", "Idle", "Agent Processes", "Group by Machine"])
            try sendClick(to: rows[2])
            #expect(listedAgents == [2, 3])
            #expect(view.agentMachineSectionsForTesting.count == 2)
            try sendClick(to: rows[5])
            #expect(view.agentMachineSectionsForTesting.isEmpty)
            view.agentFilter.close()
        }
    }
}
