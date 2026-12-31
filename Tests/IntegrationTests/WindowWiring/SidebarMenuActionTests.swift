import AppKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
final class SidebarMenuActionTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private var root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-sidebar-menu-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), initialCWD: root)
        c.mountAndStart()
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func confirm(_ title: String, in c: WindowController) throws {
        let card = try XCTUnwrap(c.forms.confirmCard)
        let button = try XCTUnwrap(
            descendants(of: card).compactMap { $0 as? AppButton }.first { $0.title == title })
        button.performClick(nil)
        drainMainQueue()
    }

    private func choose(_ title: String, _ items: [[RowMenu.Item]]) throws {
        try XCTUnwrap(items.joined().first { $0.title == title }, "no \(title) in the menu").run()
        drainMainQueue()
    }

    func test_removeWorktree_removesTheClickedWorktree_whileAnotherWorkspaceIsActive() throws {
        let runner = FakeRunner.install()
        let repo = root.appendingPathComponent("work", isDirectory: true)
        let folders = ["one", "two"].map { root.appendingPathComponent($0, isDirectory: true) }
        runner.repo(at: repo)
        let listing = ([repo] + folders).map { folder in
            "worktree \(folder.path)\0HEAD 9fceb02\0branch refs/heads/\(folder.lastPathComponent)\0\0"
        }
        runner.reply(["git", "worktree", "list", "--porcelain", "-z"], listing.joined())
        for folder in folders { runner.reply(["git", "worktree", "remove", "--force", folder.path]) }
        let parent = Workspace(title: "work", path: repo, tabs: [], env: [:])
        let c = makeWindow()
        for folder in folders {
            let name = folder.lastPathComponent
            c.workspacesCoordinator.openWorkspace(
                Workspace(title: name, path: folder, tabs: [], env: [:]),
                origin: WorktreeOrigin(
                    parent: parent, worktree: Worktree(path: folder, branch: name, head: "9fceb02", isLocked: false)))
        }
        let clicked = try XCTUnwrap(c.workspaces.first { $0.origin?.name == "one" }?.id)
        let active = c.activeWorkspaceID
        XCTAssertNotEqual(clicked, active, "premise: the clicked worktree is not the active workspace")
        func removed() -> [String] {
            runner.ran.filter { $0.argv.starts(with: ["git", "worktree", "remove"]) }.compactMap(\.argv.last)
        }

        try choose("Remove Worktree…", c.sidebar.view.menuItems(for: .workspace(clicked)))
        waitUntil(c.isConfirmOpen, "the confirm")
        XCTAssertEqual(removed(), [], "it asks first")
        try confirm("Remove", in: c)
        waitUntil(!removed().isEmpty, "git to remove it")

        XCTAssertEqual(removed(), [folders[0].path])
        XCTAssertEqual(c.activeWorkspaceID, active)
    }

    func test_close_endsTheAgentInADrawer_scratchAndAHiddenToolFloat_andNoOther() throws {
        let c = makeWindow()
        let probe = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "", dir: nil, widthFraction: 0.6,
            heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: KeyChord(command: true, control: true, key: "p"))
        let tab = try XCTUnwrap(c.activeWorkspace.activeID)
        let tiled = try XCTUnwrap(spawned.first)
        c.handle(.command(.toggleBottomDrawer))
        let drawer = try XCTUnwrap(spawned.last)
        let drawerID = try XCTUnwrap(
            c.controller(tab)?.paneHandles.first { $0.drawer == .bottom }?.surfaceID)
        for float in [ToolFloat.scratch, probe] {
            c.floats.toggle(float)
            c.floats.toggle(float)
        }
        XCTAssertFalse(c.floats.isOpen, "premise: both floats are hidden")
        let (scratch, tool) = (spawned[spawned.count - 2], spawned[spawned.count - 1])
        let scratchID = try XCTUnwrap(c.floats.scratch(in: tab)?.surfaceID)
        let toolID = try XCTUnwrap(c.floats.surfaceID("probe"))
        func close(_ id: SurfaceID) throws { try choose("Close", c.sidebar.view.agentMenuItems(for: id)) }

        try close(drawerID)
        XCTAssertEqual([drawer, scratch, tool, tiled].map(\.closer), [.user, nil, nil, nil])

        try close(scratchID)
        XCTAssertEqual([drawer, scratch, tool, tiled].map(\.closer), [.user, .user, nil, nil])

        tool.isBusy = true
        try close(toolID)
        XCTAssertTrue(c.isConfirmOpen, "a busy one asks first")
        XCTAssertNil(tool.closer)
        try confirm("Close", in: c)
        XCTAssertEqual([drawer, scratch, tool, tiled].map(\.closer), [.user, .user, .user, nil])
        XCTAssertNil(c.floats.surfaceID("probe"))
    }
}
