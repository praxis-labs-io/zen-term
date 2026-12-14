import AppKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized, .scopedAppConfig)
@MainActor
final class SidebarFiltersTests {
    private let configRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-sidebar-filters-\(UUID().uuidString)", isDirectory: true)
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock(),
        probeBranch: { _, _ in .init() })
    private let air = TerminalKit.Machine(id: "id-air", name: "air", state: .connected)

    init() throws {
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = configRoot
    }

    isolated deinit {
        sidebar.shutdown()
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

    private var listedAgents: [Int] { sidebar.view.agentRowsForTesting.compactMap { $0.itemForTesting?.id.raw } }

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

    @Test func agentProcesses_writesTheSettingAndReloadsIt_soEachClickFlipsIt() async throws {
        sidebar.renderAgents([agent(1, .working), agent(2, .working, role: .process)])
        #expect(listedAgents == [1, 2])

        await toggleAgentProcesses()

        #expect(listedAgents == [1])
        #expect(!GeneralConfig.current.agentProcesses)
        let written = try String(contentsOf: configRoot.appendingPathComponent("config"), encoding: .utf8)
        #expect(written.contains("agent-processes = false"))

        await toggleAgentProcesses()

        #expect(listedAgents == [1, 2])
        #expect(GeneralConfig.current.agentProcesses)
    }

    private func toggleAgentProcesses() async {
        var observer: NSObjectProtocol?
        await withCheckedContinuation { (reloaded: CheckedContinuation<Void, Never>) in
            observer = NotificationCenter.default.addObserver(forName: .configDidChange, object: nil, queue: .main) {
                _ in reloaded.resume()
            }
            sidebar.toggleAgentFilter(at: AttentionTone.allCases.count)
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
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
