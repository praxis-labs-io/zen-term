import AppKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

import struct ZenTermCore.WorkspaceOrder

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class SidebarMachineSectionsTests {
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let folds: SidebarFolds
    private var activated: [SidebarRowID] = []
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { [unowned self] in self.activated.append($0) },
        onRowAction: { _, _ in }, onAdd: {}, docked: true, revealClock: ManualClock(),
        folds: folds, probeBranch: { _, _ in .init() })
    private let air = TerminalKit.Machine(id: "id-air", name: "air", state: .connected)

    init() throws {
        folds = SidebarFolds(defaults: try TemporaryDefaults.make())
        Motion.isReduceMotionEnabled = { true }
    }

    isolated deinit {
        sidebar.shutdown()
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

    @Test func aMachinesHeader_showsItsStateInTheAddSlot_andRunsThePalettesAction() throws {
        var ran: [MachineAction] = []
        sidebar.onMachineAction = { ran.append($0) }
        let machines = [
            TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable),
            TerminalKit.Machine(id: "id-pro", name: "pro", state: .needsLogin),
            TerminalKit.Machine(id: "id-max", name: "max", state: .needsUpdate),
            TerminalKit.Machine(id: "id-lab", name: "lab", state: .connecting),
            TerminalKit.Machine(id: "id-mini", name: "mini", state: .connected),
        ]
        render(
            [Self.workspace(1, on: nil)] + machines.enumerated().map { Self.workspace($0 + 2, on: $1.name) },
            machines: machines)
        try #require(sections.map(\.machine) == [nil, "id-air", "id-pro", "id-max", "id-lab", "id-mini"])

        #expect(
            sections.map { $0.stateButtonForTesting?.tooltipLabelForTesting }
                == [nil, "Reconnect", "Log in", "Update", nil, nil])
        #expect(sections.map(\.isConnectingForTesting) == [false, false, false, false, true, false])
        #expect(
            sections.map { $0.addButtonForTesting?.isHidden } == [false, true, true, true, true, false], "one per slot")

        for section in sections { section.stateButtonForTesting?.onClick() }

        #expect(ran == [.reconnect(machine: "air"), .logIn(machine: "pro"), .update(machine: "max")])
    }

    @Test func aMachinesMenu_runsOnThatMachine_andOneMachineHasNone() throws {
        var ran: [String] = []
        sidebar.onMachineAction = { ran.append($0.title) }
        sidebar.onAddOnMachine = { ran.append("new on \($0 ?? "this Mac")") }
        sidebar.onEditMachine = { ran.append("edit \($0 ?? "this Mac")") }
        render([Self.workspace(1, on: nil)], machines: [])
        #expect(sidebar.machineMenu(for: nil) == nil)

        renderBoth(air: .unreachable)
        for machine in [nil, "id-air"] {
            for item in try #require(sidebar.machineMenu(for: machine)).items.joined() { item.run() }
        }

        #expect(ran.filter { $0 != "edit this Mac" } == ["new on this Mac", "Reconnect air", "edit id-air"])
    }

    @Test func aMachinesStateIcon_followsItsState_andGivesWayToTheAddButtonOnceConnected() throws {
        renderBoth(air: .unreachable)
        try #require(sections.count == 2)
        #expect(sections[1].stateButtonForTesting?.tooltipLabelForTesting == "Reconnect")

        renderBoth(air: .connecting)
        #expect(sections[1].stateButtonForTesting == nil)
        #expect(sections[1].isConnectingForTesting)

        renderBoth(air: .needsLogin)
        #expect(sections[1].stateButtonForTesting?.tooltipLabelForTesting == "Log in")
        #expect(!sections[1].isConnectingForTesting)

        renderBoth(air: .connected)
        #expect(sections[1].stateButtonForTesting == nil)
        #expect(sections[1].addButtonForTesting?.isHidden == false)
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

        folds.setFolded(true, "id-air")

        #expect(sections.map { $0.isFolded } == [false, true])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1"])

        folds.setFolded(false, "id-air")

        #expect(sections.map { $0.isFolded } == [false, false])
        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1", "repo 2"])
    }

    @Test func renameRevealsTheTargetWorkspaceInAFoldedMachineWithoutActivatingIt() {
        let local = Self.workspace(1, on: nil)
        let remote = Self.workspace(2, on: "air")
        render([local, remote], machines: [air], active: local)
        folds.setFolded(true, air.id)
        #expect(folds.isFolded(air.id))

        sidebar.beginRename(remote.id, placeholder: remote.givenName) { _ in }

        #expect(!folds.isFolded(air.id))
        #expect(activated.isEmpty)
    }

    private func air(_ state: TerminalKit.Machine.State) -> TerminalKit.Machine {
        TerminalKit.Machine(id: "id-air", name: "air", state: state)
    }

    private func renderBoth(air state: TerminalKit.Machine.State) {
        let machines = [air(state)]
        folds.machinesChanged(machines)
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: machines)
    }

    @Test func anOfflineMachine_dimsItsRows_withNoAddButton() throws {
        renderBoth(air: .unreachable)

        try #require(sections.count == 2)
        #expect(sections[1].addButtonForTesting?.isHidden == true)
        folds.setFolded(false, "id-air", state: .unreachable)
        #expect(sections[1].navRowsForTesting.map(\.variant) == [.faint(.workspace)])
        #expect(sections[0].navRowsForTesting.map(\.variant) == [.leading(.workspace)])

        renderBoth(air: .connected)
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

        folds.setFolded(true, "id-air")
        renderBoth(air: .needsUpdate)
        renderBoth(air: .connected)
        #expect(sections.map(\.isFolded) == [false, true])
        #expect(folds.isFolded("id-air"))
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

    @Test func aRenderMidFold_leavesTheFoldingRowsLaidOut() throws {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air")]
        render(workspaces, machines: [air], active: workspaces[1])
        Motion.isReduceMotionEnabled = { false }
        sections[1].toggleFoldAnimatedForTesting()
        try #require(sections[1].foldIsInFlightForTesting)

        render(workspaces, machines: [air], active: workspaces[1])

        #expect(sections[1].foldIsInFlightForTesting)
        #expect(Self.shown(sections[1]) == ["repo 2", "repo 3"], "the fold's lift was measured with every row shown")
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
        #expect(!folds.isFolded("id-air"))

        renderBoth(air: .needsLogin)
        #expect(sections.map(\.isFolded) == [false, true])

        sections[1].chevronForTesting.onClick()
        renderBoth(air: .connected)
        renderBoth(air: .needsLogin)
        #expect(sections.map(\.isFolded) == [false, true])
    }

    @Test func aFold_isKeptByMachineID_soARenamedMachineStaysFolded() {
        folds.setFolded(true, "id-air")

        render([Self.workspace(2, on: "air")], machines: [Machine(id: "id-air", name: "air2", state: .connected)])

        #expect(sections.map { $0.isFolded } == [false, true])
    }

    @Test func aRenamedMachine_keepsItsWorkspacesInItsSection_underTheNewName() throws {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])
        let before = sections[1]
        var added: [String?] = []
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
        folds.setFolded(true, SidebarFolds.thisMac)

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

    @Test(arguments: [
        TerminalKit.Machine.State.connected, .connecting, .unreachable, .needsLogin, .needsUpdate,
    ])
    func anEmptyListedMachine_hidesItsChevron_andRestoresChevronAndRememberedFoldWhenAWorkspaceOpens(
        _ state: TerminalKit.Machine.State
    ) throws {
        folds.setFolded(true, "id-air")
        let machine = air(state)
        render([Self.workspace(1, on: nil)], machines: [machine])

        try #require(sections.count == 2)
        #expect(sections[1].chevronForTesting.isHidden)
        #expect(!sections[1].isFolded)
        #expect(folds.isFolded("id-air"))

        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [machine])

        #expect(!sections[1].chevronForTesting.isHidden)
        #expect(sections[1].isFolded)
    }

    @Test func anEmptyThisMacSection_hidesItsChevron_andRestoresRememberedFoldWhenAWorkspaceOpens() throws {
        folds.setFolded(true, SidebarFolds.thisMac)
        render([Self.workspace(2, on: "air")], machines: [air])

        try #require(sections.map(\.machine) == [nil, "id-air"])
        #expect(sections[0].chevronForTesting.isHidden)
        #expect(!sections[0].isFolded)
        #expect(!sections[1].chevronForTesting.isHidden)

        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])

        #expect(!sections[0].chevronForTesting.isHidden)
        #expect(sections[0].isFolded)
    }

    @Test func anEmptyNewerLayoutMachine_hidesItsChevron_andKeepsItsUpdateNoticeVisible() throws {
        folds.setFolded(true, "id-air")
        render([Self.workspace(1, on: nil)], machines: [air], newerLayout: ["id-air"])

        try #require(sections.count == 2)
        #expect(sections[1].chevronForTesting.isHidden)
        #expect(!sections[1].isFolded)
        #expect(sections[1].noticeForTesting == "Update ZenTerm to show air's workspaces")

        render([Self.workspace(1, on: nil)], machines: [air(.unreachable)], newerLayout: ["id-air"])

        #expect(sections[1].chevronForTesting.isHidden)
        #expect(!sections[1].isFolded)
        #expect(sections[1].noticeForTesting == "Update ZenTerm to show air's workspaces")

        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air], newerLayout: ["id-air"])
        #expect(!sections[1].chevronForTesting.isHidden)
        #expect(sections[1].isFolded)

        render([Self.workspace(1, on: nil)], machines: [air], newerLayout: ["id-air"])
        #expect(sections[1].chevronForTesting.isHidden)
        #expect(!sections[1].isFolded)
        #expect(sections[1].noticeForTesting == "Update ZenTerm to show air's workspaces")
    }

    @Test func rowTooltips_skipFoldedSections_omitPinnedActiveInFoldedSection_andUpdateOnFoldToggle() throws {
        let mini = TerminalKit.Machine(id: "id-mini", name: "mini", state: .connected)
        let workspaces = [
            Self.workspace(1, on: nil), Self.workspace(2, on: "air"), Self.workspace(3, on: "air"),
            Self.workspace(4, on: "mini"),
        ]
        render(workspaces, machines: [air, mini], active: workspaces[1])
        try #require(sections.count == 3)

        #expect(sidebar.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting } == ["⌘⌃1", "⌘⌃2", "⌘⌃3", "⌘⌃4"])

        sections[1].chevronForTesting.onClick()

        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 1", "repo 2", "repo 4"])
        #expect(sidebar.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting } == ["⌘⌃1", nil, "⌘⌃2"])
        #expect(
            sidebar.lead.itemsForTesting.map(\.id)
                == [1, 2, 3, 4].map { SidebarRowID.workspace(WorkspaceID(raw: $0)) })

        sections[1].chevronForTesting.onClick()

        #expect(sidebar.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting } == ["⌘⌃1", "⌘⌃2", "⌘⌃3", "⌘⌃4"])

        sections[0].chevronForTesting.onClick()

        #expect(sidebar.view.rowsForTesting.map(\.titleForTesting) == ["repo 2", "repo 3", "repo 4"])
        #expect(sidebar.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting } == ["⌘⌃1", "⌘⌃2", "⌘⌃3"])
    }

    @Test func backToOneMachine_ignoresRememberedThisMacFold_inRowTooltips() {
        render(
            [Self.workspace(1, on: nil), Self.workspace(2, on: nil), Self.workspace(3, on: "air")], machines: [air])
        folds.setFolded(true, SidebarFolds.thisMac)

        render([Self.workspace(1, on: nil), Self.workspace(2, on: nil)], machines: [])

        #expect(sections.map(\.isFolded) == [false])
        #expect(sections.map(\.chevronForTesting.isHidden) == [true])
        #expect(sidebar.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting } == ["⌘⌃1", "⌘⌃2"])
    }

    @Test func aRestoredMachineScope_waitsForItsMachineToConnect() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        sidebar.restoreScope(.machine("id-air"))

        render([workspaces[0]], machines: [])
        #expect(sections.map(\.machine) == [nil])

        render(workspaces, machines: [Machine(id: "id-air", name: "air", state: .unreachable)])
        #expect(sections.map(\.machine) == [nil, "id-air"])
        #expect(sidebar.chosenScope == .machine("id-air"))

        render(workspaces, machines: [air])
        #expect(sections.map(\.machine) == ["id-air"])
    }

    @Test func aFailedRedialOfThePickedMachine_leavesAllMachinesShowing() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        func sectionsShown(_ state: TerminalKit.Machine.State) -> [String?] {
            render(workspaces, machines: [Machine(id: "id-air", name: "air", state: state)])
            return sections.map(\.machine)
        }
        sidebar.restoreScope(.machine("id-air"))

        #expect(sectionsShown(.connecting) == [nil, "id-air"])
        #expect(sectionsShown(.connected) == ["id-air"])
        #expect(sectionsShown(.connecting) == ["id-air"])
        #expect(sectionsShown(.unreachable) == [nil, "id-air"])
        #expect(sectionsShown(.connecting) == [nil, "id-air"])
        #expect(sectionsShown(.unreachable) == [nil, "id-air"])
        #expect(sectionsShown(.connected) == ["id-air"])
    }

    @Test func pickingAMachineTile_reportsTheChoiceOnce_andAllMachinesReplacesItWhileTheMachineIsOffline() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        var chosen: [SidebarMachineScope] = []
        sidebar.onScopeChosen = { [unowned self] in chosen.append(self.sidebar.chosenScope) }
        render(workspaces, machines: [air])
        sidebar.renderAgents([])

        sidebar.view.machineViews.select(2)
        sidebar.view.machineViews.select(2)
        #expect(chosen == [.machine("id-air")])

        render(workspaces, machines: [Machine(id: "id-air", name: "air", state: .unreachable)])
        sidebar.view.machineViews.select(0)
        render(workspaces, machines: [air])

        #expect(chosen == [.machine("id-air"), .all])
        #expect(sections.map(\.machine) == [nil, "id-air"])
    }

    @Test func steppingPastEitherEndOfTheTiles_wraps() {
        render([Self.workspace(1, on: nil), Self.workspace(2, on: "air")], machines: [air])

        sidebar.view.machineViews.cycle(-1)
        #expect(sidebar.shownScope == .machine("id-air"))

        sidebar.view.machineViews.cycle(1)
        #expect(sidebar.shownScope == .all)
    }

    @Test func theTileFollowsTheWindowToAnotherMachine_unlessItIsAll() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        render(workspaces, machines: [air], active: workspaces[0])

        sidebar.follow("id-air")
        #expect(sidebar.shownScope == .all)

        sidebar.view.machineViews.select(1)
        sidebar.follow("id-air")
        #expect(sidebar.shownScope == .machine("id-air"))
        #expect(sidebar.chosenScope == .machine("id-air"))
    }

    @Test func aReconnectedMachine_isPickedAgainOnlyIfTheWindowStayedOnIt() {
        let workspaces = [Self.workspace(1, on: nil), Self.workspace(2, on: "air")]
        let offline = Machine(id: "id-air", name: "air", state: .unreachable)
        render(workspaces, machines: [air], active: workspaces[1])
        sidebar.view.machineViews.select(2)

        render(workspaces, machines: [offline], active: workspaces[1])
        #expect(sidebar.shownScope == .all)
        render(workspaces, machines: [air], active: workspaces[1])
        #expect(sidebar.shownScope == .machine("id-air"))

        render(workspaces, machines: [offline], active: workspaces[1])
        sidebar.follow(nil)
        render(workspaces, machines: [air], active: workspaces[0])
        #expect(sidebar.shownScope == .all)
    }
}
