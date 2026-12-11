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

    init() throws {
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = configRoot
    }

    isolated deinit {
        sidebar.shutdown()
        ConfigLoader.defaultRootOverrideForTesting = nil
        try? FileManager.default.removeItem(at: configRoot)
    }

    private static func workspace(_ raw: Int, on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: true, name: "repo \(raw)",
            folder: URL(fileURLWithPath: "/tmp/zen-\(raw)"), firstTab: TabID(raw),
            machineID: machine.map { "id-\($0)" })
    }

    private func renderTwoMachines() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        sidebar.render(
            order: WorkspaceOrder(workspaces, machines: [air], newerLayout: []), workspaces: workspaces,
            active: nil, machines: [air], newerLayout: [])
    }

    private func agent(
        _ raw: Int, _ state: AttentionTone, on machine: String? = nil, role: SidebarAgentItem.Role = .agent
    ) -> SidebarAgentItem {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: raw), state: state, summary: "\(raw)", detail: "repo", message: nil)
        item.place = SidebarAgentItem.Place(name: "repo", order: 0, machine: machine)
        item.role = role
        item.level = role == .agent ? 0 : 1
        return item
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
        #expect(!sidebar.view.machineFilter.button.isHidden, "the filter stays to show the machine again")

        sidebar.toggleMachine(at: 1)

        #expect(sections.map(\.machine) == [nil, "id-air"])
        #expect(listedAgents == [1, 2])
        #expect(!sidebar.view.machineFilter.button.isActive)
    }

    @Test func theLastMachineShown_cannotBeUnchecked() {
        renderTwoMachines()

        sidebar.toggleMachine(at: 1)
        sidebar.toggleMachine(at: 0)

        #expect(sections.map(\.machine) == [nil])
    }

    @Test func uncheckingWorkingAgents_listsOnlyTheAgentsWaitingOnYou() {
        sidebar.renderAgents([agent(1, .working), agent(2, .blocked), agent(3, .done)])

        sidebar.toggleAgentFilter(at: 0)

        #expect(listedAgents == [2, 3])
        #expect(sidebar.view.agentFilter.button.isActive)
    }

    @Test func uncheckingAgentProcesses_writesTheSetting_andHidesProcessesBeforeTheConfigReloads() throws {
        sidebar.renderAgents([agent(1, .working), agent(2, .working, role: .process)])
        #expect(listedAgents == [1, 2])

        sidebar.toggleAgentFilter(at: 1)

        #expect(listedAgents == [1])
        let written = try String(contentsOf: configRoot.appendingPathComponent("config"), encoding: .utf8)
        #expect(written.contains("agent-processes = false"))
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
            try sendClick(to: air)

            #expect(sections.map(\.machine) == [nil])
            view.machineFilter.close()
        }
    }

    @Test func pressingTheAgentFilter_opensItsList_andARowFiltersTheAgents() async throws {
        try await withBareWindow { window in
            let view = sidebar.view
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            window.contentView?.addSubview(view)
            sidebar.renderAgents([agent(1, .working), agent(2, .blocked)])
            window.layoutIfNeeded()

            try sendClick(to: view.agentFilter.button)
            let working = try #require(view.agentFilter.rowsForTesting.first)
            try sendClick(to: working)

            #expect(listedAgents == [2])
            view.agentFilter.close()
        }
    }
}
