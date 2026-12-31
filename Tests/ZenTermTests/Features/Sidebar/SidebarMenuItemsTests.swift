import AppKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SidebarMenuItemsTests {
    private let alpha = WorkspaceID(raw: 1)
    private let beta = WorkspaceID(raw: 2)
    private let ghost = SidebarRowID.ghost("/tmp/alpha")

    private func entry(
        _ row: SidebarRowID, kind: SidebarEntry.Kind, isActive: Bool = false, isConfigured: Bool = true,
        isWorktreeRemoved: Bool = false, on machine: String? = nil
    ) -> SidebarEntry {
        SidebarEntry(
            row: row, kind: kind, name: "Alpha", pinnedName: nil, folder: URL(fileURLWithPath: "/tmp/alpha"),
            number: nil, isActive: isActive, isConfigured: isConfigured, isWorktreeRemoved: isWorktreeRemoved,
            machine: machine)
    }

    private func sidebar(
        _ entries: [SidebarEntry], run: @escaping (SidebarRowAction, SidebarRowID) -> Void = { _, _ in }
    ) -> SidebarView {
        let view = SidebarView(
            onSettings: {}, onActivate: { _ in }, onRowAction: run, onAdd: {})
        view.render([.thisMacAlone(rows: entries.map { $0.rowItem(isRepo: { _ in true }) })])
        return view
    }

    private func titles(_ groups: [[RowMenu.Item]]) -> [[String]] { groups.map { $0.map(\.title) } }

    private func menu(_ entry: SidebarEntry, isRepo: Bool = true) -> [[String]] {
        titles(entry.rowItem(isRepo: { _ in isRepo }).menuItems { _, _ in })
    }

    private var worktree: SidebarEntry.Kind {
        .worktree(
            WorktreeOrigin(
                parent: Workspace(title: "Alpha", path: URL(fileURLWithPath: "/tmp/alpha"), tabs: [], env: [:]),
                worktree: Worktree(
                    path: URL(fileURLWithPath: "/tmp/alpha-one"), branch: "one", head: "0000000", isLocked: false)))
    }

    @Test func onlyAConfiguredWorkspaceOrAGhost_makesWorktrees() {
        let worktreeRow = entry(.workspace(alpha), kind: worktree)
        let configured = entry(.workspace(alpha), kind: .workspace)
        let unconfigured = entry(.workspace(beta), kind: .workspace, isConfigured: false)
        let aRepo: (URL) -> Bool = { _ in true }

        #expect(configured.rowItem(isRepo: aRepo).makesWorktrees)
        #expect(!configured.rowItem(isRepo: { _ in false }).makesWorktrees, "worktrees need git")
        #expect(
            !unconfigured.rowItem(isRepo: aRepo).makesWorktrees,
            "the first workspace has no config entry")
        #expect(
            !worktreeRow.rowItem(isRepo: aRepo).makesWorktrees,
            "a worktree starts from its workspace")
        #expect(entry(ghost, kind: .ghost).rowItem(isRepo: aRepo).makesWorktrees)
    }

    @Test func anotherMachinesRow_makesNoWorktree_andReadsNoBranchFromThisMac() {
        let elsewhere = SidebarRowID.ghost("/tmp/alpha", machine: "air")
        let aRepo: (URL) -> Bool = { _ in true }

        #expect(!entry(.workspace(alpha), kind: .workspace, on: "air").rowItem(isRepo: aRepo).makesWorktrees)
        #expect(!entry(elsewhere, kind: .ghost, on: "air").rowItem(isRepo: aRepo).makesWorktrees)
        #expect(elsewhere != ghost, "the same folder on two machines is two rows")
    }

    @Test func theWorktreeChordOnAnotherMachinesRow_saysItIsOnAnotherMachine() {
        let refusal = SidebarController.NewWorktreeRefusal.self

        #expect(refusal.init(entry(.workspace(alpha), kind: .workspace, on: "air")) == .anotherMachine)
        #expect(
            refusal.init(entry(.workspace(alpha), kind: .workspace, isConfigured: false, on: "air")) == .anotherMachine)
        #expect(refusal.init(entry(.workspace(alpha), kind: .workspace, isConfigured: false)) == .unconfigured)
    }

    @Test func onlyARowThatMakesWorktrees_carriesThePlusButton() {
        let view = sidebar([
            entry(.workspace(alpha), kind: .workspace, isConfigured: false), entry(.workspace(beta), kind: .workspace),
        ])

        #expect(view.rowsForTesting.map { $0.hoverAccessory != nil } == [false, true])
    }

    @Test func aWorkspaceRowsMenu_onThisMac() {
        let row = SidebarRowID.workspace(alpha)
        let folder = ["Show in Finder", "Copy Path"]

        #expect(
            menu(entry(row, kind: .workspace)) == [
                ["New Worktree…"], ["Rename Workspace", "Edit Workspace…"], folder, ["Close Workspace"],
            ])
        #expect(
            menu(entry(row, kind: .workspace), isRepo: false)
                == [["Rename Workspace", "Edit Workspace…"], folder, ["Close Workspace"]])
        #expect(
            menu(entry(row, kind: .workspace, isConfigured: false))
                == [["Rename Workspace"], folder, ["Close Workspace"]], "it has no entry to edit")
    }

    @Test func aWorktreeRowsMenu_removesIt_untilItsFolderIsGone() throws {
        let row = SidebarRowID.workspace(alpha)

        #expect(
            menu(entry(row, kind: worktree)) == [
                ["Rename Workspace"], ["Show in Finder", "Copy Path"], ["Close Workspace", "Remove Worktree…"],
            ])
        #expect(
            menu(entry(row, kind: worktree, isWorktreeRemoved: true))
                == [["Rename Workspace"], ["Copy Path"], ["Close Workspace"]])
        let items = entry(row, kind: worktree).rowItem().menuItems { _, _ in }.joined()
        #expect(items.filter(\.isDestructive).map(\.title) == ["Remove Worktree…"])
    }

    @Test func aClosedParentsMenu_isTheWorkspaces_withoutRenameAndClose() {
        #expect(
            menu(entry(ghost, kind: .ghost))
                == [["New Worktree…"], ["Edit Workspace…"], ["Show in Finder", "Copy Path"]])
    }

    @Test func anotherMachinesRows_leaveOutWhatNeedsThisMac_andKeepCopyPath() {
        let open = [["Rename Workspace"], ["Copy Path"], ["Close Workspace"]]

        #expect(menu(entry(.workspace(alpha), kind: .workspace, on: "air")) == open)
        #expect(menu(entry(.workspace(alpha), kind: worktree, on: "air")) == open)
        #expect(menu(entry(.ghost("/tmp/alpha", machine: "air"), kind: .ghost, on: "air")) == [["Copy Path"]])
    }

    @Test func aMenuItem_actsOnTheRowItWasOpenedFrom_notTheActiveOne() {
        var ran: [SidebarRowID] = []
        let view = sidebar(
            [
                entry(.workspace(alpha), kind: .workspace, isActive: true), entry(.workspace(beta), kind: worktree),
            ], run: { ran.append($1) })
        let items = view.menuItems(for: .workspace(beta)).joined()

        for item in items { item.run() }

        #expect(ran == Array(repeating: .workspace(beta), count: 5))
    }

    @Test func onlyTheActiveRowsMenu_namesTheRenameAndCloseShortcuts() {
        let view = sidebar([
            entry(.workspace(alpha), kind: .workspace, isActive: true), entry(.workspace(beta), kind: .workspace),
        ])
        func shortcuts(_ id: WorkspaceID) -> [RowMenu.Item.Shortcut] {
            view.menuItems(for: .workspace(id)).joined().compactMap(\.shortcut)
        }

        #expect(
            shortcuts(alpha) == [
                .command(.command(.createWorktree)), .command(.command(.renameWorkspace)),
                .command(.command(.closeWorkspace)),
            ])
        #expect(shortcuts(beta) == [.command(.command(.createWorktree))])
    }

    @Test func theCollapsedNamesMenu_isTheActiveWorkspaces() {
        let lead = CollapsedSidebarLead()
        var ran: [SidebarRowID] = []
        lead.onRowAction = { ran.append($1) }
        let active = entry(.workspace(beta), kind: worktree, isActive: true)
        lead.setItems([entry(.workspace(alpha), kind: .workspace), active].map { $0.rowItem(isRepo: { _ in true }) })

        #expect(titles(lead.menuItems) == menu(active))
        lead.menuItems.joined().first?.run()
        #expect(ran == [.workspace(beta)])
    }

    @Test func everyAgentRow_offersClose_andOnlyAFloatThatCanDockOffersDock() {
        let view = sidebar([])
        let (float, drawer) = (SurfaceID(raw: 1), SurfaceID(raw: 2))
        var ran: [String] = []
        view.canDockAgent = { $0 == float }
        view.onDockAgent = { ran.append("dock \($0.raw)") }
        view.onCloseAgent = { ran.append("close \($0.raw)") }

        #expect(titles(view.agentMenuItems(for: float)) == [["Dock Float"], ["Close"]])
        #expect(titles(view.agentMenuItems(for: drawer)) == [["Close"]])
        for item in view.agentMenuItems(for: float).joined() { item.run() }
        #expect(ran == ["dock 1", "close 1"])
    }

    @Test func aMenuItemsKeycap_isItsShortcutFromTheKeymap() {
        let close = RowMenu.Item(title: "Close Workspace", shortcut: .command(.command(.closeWorkspace))) {}
        let rename = RowMenu.Item(title: "Rename Workspace", shortcut: nil) {}

        #expect(
            RowMenu.content(close).trailing == .keycap(CommandCatalog.spec(for: .command(.closeWorkspace)).shortcut))
        #expect(RowMenu.content(rename).trailing == nil)
        #expect(
            RowMenu.content(RowMenu.Item(title: "Run", shortcut: .returnKey) {}).trailing == .keycap("⏎"),
            "Return is not in the keymap, so the menu names it itself")
    }
}
