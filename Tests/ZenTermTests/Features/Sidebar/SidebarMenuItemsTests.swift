import AppKit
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
        on machine: String? = nil
    ) -> SidebarEntry {
        SidebarEntry(
            row: row, kind: kind, name: "Alpha", pinnedName: nil, folder: URL(fileURLWithPath: "/tmp/alpha"),
            number: nil, isActive: isActive, isConfigured: isConfigured, isWorktreeRemoved: false, machine: machine)
    }

    private func item(_ id: SidebarRowID, isActive: Bool = false, makesWorktrees: Bool) -> SidebarRowItem {
        let variant: NavRow.Variant = if case .ghost = id { .faint(.closedWorkspace) } else { .leading(.workspace) }
        return SidebarRowItem(
            id: id, variant: variant, name: "Alpha", detail: nil, number: nil, isActive: isActive,
            makesWorktrees: makesWorktrees)
    }

    private func sidebar(_ items: [SidebarRowItem]) -> SidebarView {
        let view = SidebarView(
            onSettings: {}, onActivate: { _ in }, onNewWorktree: { _ in }, onRenameWorkspace: { _ in },
            onCloseWorkspace: { _ in }, onAdd: {})
        view.render([.thisMacAlone(rows: items)])
        return view
    }

    private func titles(_ groups: [[RowMenu.Item]]) -> [String] { groups.flatMap { $0.map(\.title) } }

    @Test func onlyAConfiguredWorkspaceOrAGhost_makesWorktrees() {
        let parent = Workspace(title: "Alpha", path: URL(fileURLWithPath: "/tmp/alpha"), tabs: [], env: [:])
        let worktree = Worktree(
            path: URL(fileURLWithPath: "/tmp/alpha-one"), branch: "one", head: "0000000", isLocked: false)

        let worktreeRow = entry(.workspace(alpha), kind: .worktree(WorktreeOrigin(parent: parent, worktree: worktree)))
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
            item(.workspace(alpha), makesWorktrees: false), item(.workspace(beta), makesWorktrees: true),
        ])

        #expect(view.rowsForTesting.map { $0.hoverAccessory != nil } == [false, true])
    }

    @Test func aWorkspaceRowsMenu_offersRenameAndClose_andNewWorktreeOnlyWhereItMakesThem() {
        let view = sidebar([
            item(.workspace(alpha), makesWorktrees: false), item(.workspace(beta), makesWorktrees: true),
            item(ghost, makesWorktrees: true),
        ])

        #expect(titles(view.menuItems(for: .workspace(alpha))) == ["Rename Workspace…", "Close Workspace"])
        #expect(
            titles(view.menuItems(for: .workspace(beta)))
                == ["New Worktree…", "Rename Workspace…", "Close Workspace"])
        #expect(titles(view.menuItems(for: ghost)) == ["New Worktree…"], "a ghost is not open to close")
    }

    @Test func onlyTheActiveRowsMenu_namesTheRenameAndCloseShortcuts() {
        let view = sidebar([
            item(.workspace(alpha), isActive: true, makesWorktrees: true),
            item(.workspace(beta), makesWorktrees: true),
        ])

        #expect(
            view.menuItems(for: .workspace(alpha)).flatMap { $0.map(\.shortcut) }
                == [.command(.createWorktree), .command(.renameWorkspace), .command(.closeWorkspace)])
        #expect(
            view.menuItems(for: .workspace(beta)).flatMap { $0.map(\.shortcut) } == [
                .command(.createWorktree), nil, nil,
            ])
    }

    @Test func aMenuItemsKeycap_isItsShortcutFromTheKeymap() {
        let close = RowMenu.Item(title: "Close Workspace", shortcut: .command(.closeWorkspace)) {}
        let rename = RowMenu.Item(title: "Rename Workspace…", shortcut: nil) {}

        #expect(RowMenu.content(close).trailing == .keycap(CommandCatalog.spec(for: .closeWorkspace).shortcut))
        #expect(RowMenu.content(rename).trailing == nil)
        #expect(
            RowMenu.content(RowMenu.Item(title: "Run", shortcut: .returnKey) {}).trailing == .keycap("⏎"),
            "Return is not in the keymap, so the menu names it itself")
    }
}
