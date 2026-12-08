import AppKit
import Testing

@testable import ZenTerm

@MainActor
struct SidebarRowMenuItemsTests {
    private let alpha = WorkspaceID(raw: 1)
    private let beta = WorkspaceID(raw: 2)
    private let ghost = SidebarRowID.ghost("/tmp/alpha")

    private func entry(
        _ row: SidebarRowID, kind: SidebarController.Entry.Kind, isActive: Bool = false, isConfigured: Bool = true
    ) -> SidebarController.Entry {
        SidebarController.Entry(
            row: row, kind: kind, name: "Alpha", pinnedName: nil, folder: URL(fileURLWithPath: "/tmp/alpha"),
            number: nil, isActive: isActive, isConfigured: isConfigured, isWorktreeRemoved: false)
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
        view.render(items)
        return view
    }

    private func titles(_ groups: [[SidebarRowMenu.Item]]) -> [String] { groups.flatMap { $0.map(\.title) } }

    @Test func onlyAConfiguredWorkspaceOrAGhost_makesWorktrees() {
        let parent = Workspace(title: "Alpha", path: URL(fileURLWithPath: "/tmp/alpha"), tabs: [], env: [:])
        let worktree = Worktree(
            path: URL(fileURLWithPath: "/tmp/alpha-one"), branch: "one", head: "0000000", isLocked: false)

        let worktreeRow = entry(.workspace(alpha), kind: .worktree(WorktreeOrigin(parent: parent, worktree: worktree)))
        let configured = entry(.workspace(alpha), kind: .workspace)
        let unconfigured = entry(.workspace(beta), kind: .workspace, isConfigured: false)
        let aRepo: (URL) -> Bool = { _ in true }

        #expect(SidebarController.rowItem(configured, isRepo: aRepo).makesWorktrees)
        #expect(!SidebarController.rowItem(configured, isRepo: { _ in false }).makesWorktrees, "worktrees need git")
        #expect(
            !SidebarController.rowItem(unconfigured, isRepo: aRepo).makesWorktrees,
            "the first workspace has no config entry")
        #expect(
            !SidebarController.rowItem(worktreeRow, isRepo: aRepo).makesWorktrees,
            "a worktree starts from its workspace")
        #expect(SidebarController.rowItem(entry(ghost, kind: .ghost), isRepo: aRepo).makesWorktrees)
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
            view.menuItems(for: .workspace(alpha)).flatMap { $0.map(\.action) }
                == [.createWorktree, .renameWorkspace, .closeWorkspace])
        #expect(view.menuItems(for: .workspace(beta)).flatMap { $0.map(\.action) } == [.createWorktree, nil, nil])
    }

    @Test func aMenuItemsKeycap_isItsShortcutFromTheKeymap() {
        let close = SidebarRowMenu.Item(title: "Close Workspace", action: .closeWorkspace) {}
        let rename = SidebarRowMenu.Item(title: "Rename Workspace…", action: nil) {}

        #expect(SidebarRowMenu.content(close).trailing == .keycap(CommandCatalog.spec(for: .closeWorkspace).shortcut))
        #expect(SidebarRowMenu.content(rename).trailing == nil)
    }
}
