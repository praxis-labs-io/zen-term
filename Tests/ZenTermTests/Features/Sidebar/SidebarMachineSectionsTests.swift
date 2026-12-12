import AppKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class SidebarMachineSectionsTests {
    private let suite = "zenterm-sidebar-folds-\(UUID().uuidString)"
    private let originalFolds = SidebarFolds.shared
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private var activated: [SidebarRowID] = []
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { [unowned self] in self.activated.append($0) },
        onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock())
    private let air = TerminalKit.Machine(id: "id-air", name: "air", state: .connected)

    init() {
        SidebarFolds.shared = SidebarFolds(defaults: UserDefaults(suiteName: suite)!)
        Motion.isReduceMotionEnabled = { true }
    }

    isolated deinit {
        sidebar.shutdown()
        UserDefaults().removePersistentDomain(forName: suite)
        SidebarFolds.shared = originalFolds
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    private static func workspace(_ raw: Int, on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: true, name: "repo \(raw)",
            folder: URL(fileURLWithPath: "/tmp/zen-\(raw)"), firstTab: TabID(raw),
            machineID: machine.map { "id-\($0)" })
    }

    private func render(
        _ workspaces: [WorkspaceController], machines: [TerminalKit.Machine], newerLayout: Set<String> = [],
        active: WorkspaceController? = nil
    ) {
        sidebar.render(
            order: WorkspaceOrder(workspaces, machines: machines, newerLayout: newerLayout), workspaces: workspaces,
            active: active, machines: machines, newerLayout: newerLayout)
    }

    private var sections: [SidebarMachineSection] { sidebar.view.sectionsForTesting }

    @Test func oneMachine_isTheWorkspacesSection_withItsAddButton_andNoChevron() throws {
        render([Self.workspace(1, on: nil)], machines: [])

        let only = try #require(sections.first)
        #expect(sections.count == 1)
        #expect(only.captionForTesting == "Workspaces")
        #expect(only.chevronForTesting.isHidden)
        #expect(!sidebar.view.addButtonForTesting.isHidden)
        #expect(only.rows.count == 1)
    }

    @Test func aSecondMachine_givesEachMachineASection_namedForIt_eachWithItsOwnAddButton() throws {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])

        #expect(sections.map(\.machine) == [nil, "id-air"])
        #expect(sections.map(\.captionForTesting) == [SidebarSectionItem.thisMacName, "air"])
        #expect(sections.map(\.chevronForTesting.isHidden) == [false, false])
        #expect(sections.map { $0.navRowsForTesting.map { $0.titleForTesting } } == [["repo 1"], ["repo 2"]])
        #expect(sidebar.view.addButtonForTesting.superview === sections[0])
        #expect(!sidebar.view.addButtonForTesting.isHidden)
        let airAdd = try #require(sections[1].addButtonForTesting)
        #expect(airAdd !== sidebar.view.addButtonForTesting)
        #expect(airAdd.superview === sections[1])
        #expect(!airAdd.isHidden)
    }

    @Test(arguments: [TerminalKit.Machine.State.connecting, .unreachable, .needsLogin, .needsUpdate])
    func aMachineThatIsNotConnected_hidesItsAddButton(_ state: TerminalKit.Machine.State) throws {
        render(
            [Self.workspace(1, on: nil), Self.workspace(2, on: "air")],
            machines: [Machine(id: "id-air", name: "air", state: state)])

        #expect(try #require(sections[1].addButtonForTesting).isHidden)
        #expect(!sidebar.view.addButtonForTesting.isHidden)
    }

    @Test func aMachineWhoseLayoutANewerAppWrote_hidesItsAddButton() throws {
        render([Self.workspace(1, on: nil)], machines: [air], newerLayout: ["id-air"])

        #expect(try #require(sections[1].addButtonForTesting).isHidden)
    }

    @Test func rowTooltips_nameTheShortcutForTheirPlaceInTheSidebar() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: nil)], machines: [])

        let tooltips = sidebar.view.rowsForTesting.compactMap(\.tooltip)
        #expect(tooltips.map(\.label) == ["Switch workspace", "Switch workspace"])
        #expect(tooltips.map(\.shortcutForTesting) == ["⌘⌃1", "⌘⌃2"])
    }

    @Test func aMachinesHeader_offersWhatItNeeds_andRunsThePalettesAction() throws {
        var ran: [MachineAction] = []
        sidebar.onMachineAction = { ran.append($0) }
        let machines = [
            TerminalKit.Machine(id: "id-air", name: "air", state: .needsLogin),
            TerminalKit.Machine(id: "id-pro", name: "pro", state: .needsUpdate),
            TerminalKit.Machine(id: "id-mini", name: "mini", state: .connected),
        ]
        render(
            [
                Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "pro"),
                Self.workspace(4, on: "mini"),
            ], machines: machines)
        try #require(sections.map(\.machine) == [nil, "id-air", "id-pro", "id-mini"])

        #expect(sections.map(\.actionForTesting.isHidden) == [true, false, false, true])
        #expect(sections.map { $0.addButtonForTesting?.isHidden } == [false, true, true, false], "one per slot")
        #expect(sections[1].actionForTesting.title == "Log In")
        #expect(sections[2].actionForTesting.title == "Update")

        sections[1].actionForTesting.performClick(nil)
        sections[2].actionForTesting.performClick(nil)

        #expect(ran == [.logIn(machine: "air"), .update(machine: "pro")])
    }

    @Test func aMachineTheServerHasNotListed_hasNoChevron() throws {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "mini")], machines: [])

        try #require(sections.map(\.machine) == [nil, "id-mini"])
        #expect(sections[1].chevronForTesting.isHidden)
    }

    @Test func aMachineWithANewerLayout_showsTheUpdateRow_andNoWorkspaceRows() throws {
        render([Self.workspace(1, on: nil)], machines: [air], newerLayout: ["id-air"])

        try #require(sections.count == 2)
        #expect(sections[1].noticeForTesting == "Update ZenTerm to show air's workspaces")
        #expect(sections[1].rows.isEmpty)
        #expect(sections[0].noticeForTesting == nil)
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])
    }

    @Test func aFoldRememberedForAMachine_foldsItsSection_inEverySidebar_andTakesItsRowsOutOfTheWalk() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])

        SidebarFolds.shared.setFolded(true, "id-air")

        #expect(sections.map { $0.isFolded } == [false, true])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])

        SidebarFolds.shared.setFolded(false, "id-air")

        #expect(sections.map { $0.isFolded } == [false, false])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1", "repo 2"])
    }

    private func air(_ state: TerminalKit.Machine.State) -> TerminalKit.Machine {
        TerminalKit.Machine(id: "id-air", name: "air", state: state)
    }

    private func renderBoth(air state: TerminalKit.Machine.State) {
        let machines = [air(state)]
        SidebarFolds.shared.machinesChanged(machines)
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: machines)
    }

    @Test func anOfflineMachine_dimsItsRows_andItsCaptionSaysItsState_withNoAddButton() throws {
        renderBoth(air: .unreachable)

        try #require(sections.count == 2)
        #expect(sections[1].stateWordForTesting == "Not Connected")
        #expect(sections[0].stateWordForTesting == nil)
        #expect(sections[1].addButtonForTesting?.isHidden == true)
        SidebarFolds.shared.setFolded(false, "id-air", state: .unreachable)
        #expect(sections[1].navRowsForTesting.map(\.variant) == [.faint(.workspace)])
        #expect(sections[0].navRowsForTesting.map(\.variant) == [.leading(.workspace)])

        renderBoth(air: .needsLogin)
        #expect(sections[1].stateWordForTesting == nil, "the Log In button says it")
        #expect(!sections[1].actionForTesting.isHidden)
        renderBoth(air: .needsUpdate)
        #expect(sections[1].stateWordForTesting == "Needs Update")
        renderBoth(air: .connected)
        #expect(sections[1].stateWordForTesting == nil)
        #expect(sections[1].addButtonForTesting?.isHidden == false)
        #expect(sections[1].navRowsForTesting.map(\.variant) == [.leading(.workspace)])
    }

    @Test func aMachineGoingOffline_folds_andReturnsToItsRememberedFold_whenItReconnects() {
        renderBoth(air: .connected)
        #expect(sections.map(\.isFolded) == [false, false])

        renderBoth(air: .unreachable)
        #expect(sections.map(\.isFolded) == [false, true])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])

        renderBoth(air: .connected)
        #expect(sections.map(\.isFolded) == [false, false])

        SidebarFolds.shared.setFolded(true, "id-air")
        renderBoth(air: .needsUpdate)
        renderBoth(air: .connected)
        #expect(sections.map(\.isFolded) == [false, true])
        #expect(SidebarFolds.shared.isFolded("id-air"))
    }

    private static func shown(_ section: SidebarMachineSection) -> [String] {
        section.navRowsForTesting.filter { !$0.isHidden }.map(\.titleForTesting)
    }

    @Test func aFoldedSection_keepsOnlyTheActiveWorkspace_shownAndInTheWalk() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air")]
        render(workspaces, machines: [air(.unreachable)], active: workspaces[1])

        try #require(sections.map(\.isFolded) == [false, true])
        #expect(Self.shown(sections[1]) == ["repo 2"])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1", "repo 2"])

        render(workspaces, machines: [air(.unreachable)], active: workspaces[2])
        #expect(Self.shown(sections[1]) == ["repo 3"])
        render(workspaces, machines: [air(.connected)], active: workspaces[2])
        #expect(Self.shown(sections[1]) == ["repo 2", "repo 3"])
    }

    @Test func anActiveWorkspaceOnAHiddenMachine_showsItsHeaderAndItsRowAlone_whileItStaysActive() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air")]
        render(workspaces, machines: [air(.connected)], active: workspaces[0])
        sidebar.toggleMachine(at: 1)
        try #require(sections.map(\.machine) == [nil])

        render(workspaces, machines: [air(.connected)], active: workspaces[1])

        try #require(sections.map(\.machine) == [nil, "id-air"])
        #expect(Self.shown(sections[1]) == ["repo 2"])
        #expect(sidebar.hiddenMachines == ["id-air"], "the filter keeps the machine hidden")

        render(workspaces, machines: [air(.connected)], active: workspaces[0])

        #expect(sections.map(\.machine) == [nil])
    }

    @Test func unfoldingAHiddenMachinesActiveSection_checksTheMachineAgain_andSavesNoFold() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air")]
        render(workspaces, machines: [air(.connected)], active: workspaces[0])
        sidebar.toggleMachine(at: 1)
        render(workspaces, machines: [air(.connected)], active: workspaces[1])
        var filterChanges = 0
        sidebar.onMachineFilterChanged = { filterChanges += 1 }

        sections[1].chevronForTesting.onClick()

        #expect(sidebar.hiddenMachines.isEmpty)
        #expect(filterChanges == 1)
        try #require(sections.map(\.machine) == [nil, "id-air"])
        #expect(!sections[1].isFolded)
        #expect(Self.shown(sections[1]) == ["repo 2", "repo 3"])
        #expect(!SidebarFolds.shared.isFolded("id-air"), "an expand leaves the machine unfolded, as before the hide")
    }

    @Test func switchingWorkspacesMidFold_landsTheFoldOnTheNewActiveRow() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air")]
        render(workspaces, machines: [air], active: workspaces[1])
        Motion.isReduceMotionEnabled = { false }
        sections[1].toggleFoldAnimatedForTesting()
        try #require(sections[1].foldIsInFlightForTesting)

        render(workspaces, machines: [air], active: workspaces[2])

        #expect(!sections[1].foldIsInFlightForTesting)
        #expect(Self.shown(sections[1]) == ["repo 3"])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1", "repo 3"])
    }

    @Test func aFoldedSectionWithoutTheActiveWorkspace_foldsToItsCaptionAlone() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        render(workspaces, machines: [air(.unreachable)], active: workspaces[0])
        sidebar.view.layoutSubtreeIfNeeded()

        try #require(sections.map(\.isFolded) == [false, true])
        #expect(Self.shown(sections[1]).isEmpty)
        #expect(sections[1].clipHeightForTesting == 0)
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])
    }

    @Test func aMachineStillConnecting_neverFolds() {
        renderBoth(air: .connecting)

        #expect(sections.map(\.isFolded) == [false, false])
    }

    @Test func anUnfoldByHandWhileOffline_holdsUntilTheStateChanges_andLeavesTheRememberedFold() throws {
        renderBoth(air: .unreachable)
        try #require(sections.map(\.isFolded) == [false, true])

        sections[1].chevronForTesting.onClick()
        #expect(sections.map(\.isFolded) == [false, false])
        renderBoth(air: .unreachable)
        #expect(sections.map(\.isFolded) == [false, false])
        #expect(!SidebarFolds.shared.isFolded("id-air"))

        renderBoth(air: .needsLogin)
        #expect(sections.map(\.isFolded) == [false, true])

        sections[1].chevronForTesting.onClick()
        renderBoth(air: .connected)
        renderBoth(air: .needsLogin)
        #expect(sections.map(\.isFolded) == [false, true])
    }

    @Test func aFold_isKeptByMachineID_soARenamedMachineStaysFolded() {
        SidebarFolds.shared.setFolded(true, "id-air")

        render([Self.workspace(2, on: "air")], machines: [Machine(id: "id-air", name: "air2", state: .connected)])

        #expect(sections.map { $0.isFolded } == [false, true])
    }

    @Test func aRenamedMachine_keepsItsWorkspacesInItsSection_underTheNewName() throws {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])
        let before = sections[1]
        var added: [String] = []
        sidebar.onAddOnMachine = { added.append($0) }

        render(
            [Self.workspace(1, on: nil), Self.workspace(2, on: "air")],
            machines: [Machine(id: "id-air", name: "laptop", state: .connected)])

        #expect(sections.map(\.captionForTesting) == [SidebarSectionItem.thisMacName, "laptop"])
        #expect(sections.map { $0.navRowsForTesting.map { $0.titleForTesting } } == [["repo 1"], ["repo 2"]])
        let add = try #require(sections[1].addButtonForTesting)
        #expect(add.accessibilityLabel() == "New workspace on laptop")
        add.onClick()
        #expect(added == ["id-air"])
        #expect(sections[1] === before, "the section and its rows stay, so a focused row keeps its focus")
    }

    @Test func theTabBarsList_groupsWorkspacesUnderTheirMachine_onlyPastOneMachine() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])
        let rows = sidebar.lead.itemsForTesting
        #expect(rows.map(\.id) == [.workspace(WorkspaceID(raw: 1)), .workspace(WorkspaceID(raw: 2))])
        #expect(
            sidebar.lead.captions(visible: Array(rows.indices)) == [0: sections[0].captionForTesting, 1: "air"])

        render([Self.workspace(1, on: nil)], machines: [])

        #expect(sidebar.lead.captions(visible: [0]).isEmpty)
    }

    @Test func backToOneMachine_theSidebarIsTheWorkspacesSectionAgain() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])
        SidebarFolds.shared.setFolded(true, SidebarFolds.thisMac)

        render([Self.workspace(1, on: nil)], machines: [])

        #expect(sections.map(\.captionForTesting) == ["Workspaces"])
        #expect(sections.map { $0.isFolded } == [false])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])
    }

    @Test func anotherMachinesClosedParent_isALabel_thatNoClickFocusOrPickerReaches() throws {
        let parent = Workspace(title: "repo", path: URL(fileURLWithPath: "/tmp/zen-repo"), tabs: [], env: [:])
        let path = URL(fileURLWithPath: "/tmp/zen-repo-wt")
        let worktree = WorkspaceController(
            id: WorkspaceID(raw: 2), isConfigured: false, name: nil, folder: path, firstTab: TabID(2),
            origin: WorktreeOrigin(
                parent: parent, worktree: Worktree(path: path, branch: "wt", head: "", isLocked: false)),
            machineID: "id-air")
        render([Self.workspace(1, on: nil), worktree], machines: [air])
        let ghost = SidebarRowID.ghost("/tmp/zen-repo", machine: "id-air")
        let label = try #require(sections[1].navRowsForTesting.first)

        _ = label.accessibilityPerformPress()

        #expect(activated.isEmpty)
        #expect(!sidebar.view.focusStop(.row(ghost)))
        #expect(!sidebar.lead.itemsForTesting.map(\.id).contains(ghost))
        #expect(sidebar.lead.itemsForTesting.map(\.id).contains(.workspace(WorkspaceID(raw: 2))))
    }
}
