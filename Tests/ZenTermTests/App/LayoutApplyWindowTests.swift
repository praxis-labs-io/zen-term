import AppKit
import LayoutKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class LayoutApplyWindowTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var addresses: [ObjectIdentifier: String] = [:]
    private var spawned: [RecordingSurface] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        // swiftlint:disable:next window_controller_in_tests - another writer's change closes and opens tabs through the window's own paths
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        c.mountAndStart()
        controller = c
        return c
    }

    private func address(_ surface: TerminalSurface) -> String? { addresses[ObjectIdentifier(surface)] }

    private func hiddenScratch(_ c: WindowController) throws -> RecordingSurface {
        let before = spawned.count
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratch = try XCTUnwrap(spawned.dropFirst(before).first, "opening Scratch spawns a shell")
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        return scratch
    }

    private func surface(of c: WindowController, tab: TabID) throws -> RecordingSurface {
        try XCTUnwrap(c.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
    }

    func test_aTabClosedElsewhereClosesHere_detachingItsTerminalsBeforeTheyEnd() throws {
        let c = makeWindow()
        c.newTabForTesting()
        let (closing, staying) = (c.tabOrderForTesting[0], c.tabOrderForTesting[1])
        let ended = try surface(of: c, tab: closing)
        let kept = try surface(of: c, tab: staying)
        addresses = [ObjectIdentifier(ended): "t1", ObjectIdentifier(kept): "t2"]
        c.selectTabForTesting(index: 0)
        let scratch = try hiddenScratch(c)
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        workspace.tabs.removeFirst()
        var detached: [ObjectIdentifier] = []
        var endedBeforeDetach: Bool?

        c.apply(
            [workspace], on: nil, address: address,
            detach: { surfaces in
                detached += surfaces.map(ObjectIdentifier.init)
                endedBeforeDetach = ended.terminated || scratch.terminated
            })

        XCTAssertEqual(c.tabOrderForTesting, [staying])
        XCTAssertEqual(Set(detached), [ObjectIdentifier(ended), ObjectIdentifier(scratch)])
        XCTAssertEqual(endedBeforeDetach, false, "a terminal ended before its detach ends on its server too")
        XCTAssertEqual(c.activeTabIDForTesting, staying)
        XCTAssertFalse(kept.terminated)
    }

    func test_aTabAddedElsewhereOpensHere_itsPaneAttachingByAddress_andTheShownTabKeepsItsSurface() throws {
        let c = makeWindow()
        let shown = c.tabOrderForTesting[0]
        let kept = try surface(of: c, tab: shown)
        addresses = [ObjectIdentifier(kept): "t1"]
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        let added = LayoutDocument.Tab(
            key: UUID(), name: "added", panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t9")),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
        workspace.tabs.append(added)

        c.apply([workspace], on: nil, address: address, detach: { _ in XCTFail("nothing left") })

        XCTAssertEqual(c.tabOrderForTesting.count, 2)
        XCTAssertEqual(c.tabOrderForTesting.compactMap { c.controllerForTesting(tab: $0)?.key }.last, added.key)
        XCTAssertTrue(c.awaitsReattach(to: "t9"))
        XCTAssertFalse(c.awaitsReattach(to: "t1"))
        XCTAssertTrue(try surface(of: c, tab: shown) === kept)
        XCTAssertFalse(kept.terminated)
    }

    func test_aWorkspaceRenamedElsewhereShowsItsNameHere_refreshingThePickersWithoutWritingBack() throws {
        let c = makeWindow()
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        c.pollTitlesForTesting()
        var pickersRefreshed = 0
        var layoutChanges = 0
        c.onOpenWorkspacesChanged = { pickersRefreshed += 1 }
        c.onLayoutChanged = { layoutChanges += 1 }
        let apply = { c.apply([workspace], on: nil, address: self.address, detach: { XCTAssertTrue($0.isEmpty) }) }

        workspace.pinnedName = c.window.title
        apply()
        XCTAssertEqual(pickersRefreshed, 1, "a pin that keeps the name still changes a worktree's picker row")

        workspace.pinnedName = "Renamed Elsewhere"
        apply()
        XCTAssertEqual(c.window.title, "Renamed Elsewhere")
        XCTAssertEqual(c.sidebarForTesting.view.rowsForTesting.map(\.titleForTesting), ["Renamed Elsewhere"])
        XCTAssertEqual(pickersRefreshed, 2, "the pickers and the menu bar keep the old name")
        XCTAssertEqual(layoutChanges, 0, "applying another writer's rename wrote it back")
    }

    func test_aPaneSplitElsewhereKeepsKeyFocusOnThePaneThatStayed() throws {
        let c = makeWindow()
        let tab = c.tabOrderForTesting[0]
        let kept = try surface(of: c, tab: tab)
        addresses = [ObjectIdentifier(kept): "t1"]
        XCTAssertTrue(c.window.firstResponder === kept.view)
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        let stayed = try XCTUnwrap(workspace.tabs.first?.panes.terminals.first)
        workspace.tabs[0].panes = .split(
            axis: .vertical, ratio: 0.5, a: .leaf(stayed),
            b: .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t2")))

        c.apply([workspace], on: nil, address: address, detach: { XCTAssertTrue($0.isEmpty, "nothing left") })

        XCTAssertEqual(c.controllerForTesting(tab: tab)?.allSurfaces.count, 2)
        XCTAssertTrue(c.window.firstResponder === kept.view, "the rebuild dropped the pane's keyboard focus")
    }

    func test_aWorkspaceClosedElsewhereClosesHere_detachingItsTabsScratchBeforeItEnds() throws {
        let c = makeWindow()
        let first = c.activeWorkspaceIDForTesting
        let closing = c.addWorkspaceForTesting(name: "closing", folder: FileManager.default.temporaryDirectory)
        c.activateWorkspaceForTesting(closing)
        let tab = try XCTUnwrap(c.tabIDsForTesting(workspace: closing).first)
        let pane = try surface(of: c, tab: tab)
        let scratch = try hiddenScratch(c)
        addresses = [ObjectIdentifier(pane): "t1"]
        let kept = try XCTUnwrap(
            c.layout(address: address).first { $0.folder != FileManager.default.temporaryDirectory.path })
        var detached: [ObjectIdentifier] = []
        var endedBeforeDetach: Bool?

        c.apply(
            [kept], on: nil, address: address,
            detach: { surfaces in
                detached += surfaces.map(ObjectIdentifier.init)
                endedBeforeDetach = pane.terminated || scratch.terminated
            })

        XCTAssertEqual(c.activeWorkspaceIDForTesting, first)
        XCTAssertTrue(c.tabIDsForTesting(workspace: closing).isEmpty)
        XCTAssertEqual(Set(detached), [ObjectIdentifier(pane), ObjectIdentifier(scratch)])
        XCTAssertEqual(endedBeforeDetach, false, "a terminal ended before its detach ends on its server too")
    }

    func test_aWorkspaceAddedElsewhereOpensAsRestored_neverReattachingAnAddressTheRestoreDropped() throws {
        let c = makeWindow()
        let shown = c.layout(address: address)
        let added = LayoutDocument.Workspace(
            key: UUID(), folder: "/tmp", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t9")),
                    drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
            ])
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: [added], core: "another-store"), live: [], core: "this-store",
            views: [], configs: [])

        c.apply(
            shown + [added], on: nil, opening: restore.windows.flatMap(\.workspaces), address: address,
            detach: { XCTAssertTrue($0.isEmpty, "nothing left") })

        XCTAssertEqual(c.layout(address: address).map(\.key), shown.map(\.key) + [added.key])
        XCTAssertFalse(c.awaitsReattach(to: "t9"), "the restore started this pane fresh")
    }

    func test_aRecipeTabAddedElsewhereToAConfiguredWorkspaceTakesItsConfig() throws {
        let c = makeWindow()
        let folder = FileManager.default.temporaryDirectory
        let configured = c.addWorkspaceForTesting(name: "configured", folder: folder)
        let config = Workspace(
            title: "configured", path: folder, tabs: [.init(bottom: "btop")], env: ["ZEN_APPLY_TEST": "1"])
        var workspace = try XCTUnwrap(c.layout(address: address).first { $0.folder == folder.path })
        let added = LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder.path, terminal: nil)),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: LayoutDocument.Recipe(tab: 0, mainPane: 0))
        workspace.tabs.append(added)
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: [workspace]), live: [], views: [], configs: [config],
            repoRoot: { _ in nil })
        let gaining = try XCTUnwrap(restore.windows.flatMap(\.workspaces).first)
        let before = spawned.count

        c.apply(
            c.layout(address: address).filter { $0.key != workspace.key } + [workspace], on: nil,
            gaining: [workspace.key: gaining], address: address, detach: { XCTAssertTrue($0.isEmpty, "nothing left") })

        let tab = try XCTUnwrap(c.tabIDsForTesting(workspace: configured).last)
        let opened = try XCTUnwrap(c.controllerForTesting(tab: tab))
        XCTAssertEqual(opened.key, added.key)
        XCTAssertEqual(opened.recipeTab, 0)
        XCTAssertEqual(opened.bottomDrawerCommand, "btop")
        let pane = try XCTUnwrap(spawned.dropFirst(before).first)
        XCTAssertEqual(pane.lastConfig?.environment["ZEN_APPLY_TEST"], "1")
    }

    func test_aParentPaneClosedElsewhereLeavesTheChildTheDocumentKeeps() throws {
        let c = makeWindow()
        c.newTabForTesting()
        let (closing, staying) = (c.tabOrderForTesting[0], c.tabOrderForTesting[1])
        let parent = try XCTUnwrap(c.controllerForTesting(tab: closing)?.paneHandles.first?.token)
        let child = try XCTUnwrap(c.controllerForTesting(tab: staying)?.paneHandles.first)
        c.updateRecord(pane: child.token) { $0.parent = parent }
        addresses = [ObjectIdentifier(try surface(of: c, tab: closing)): "t1", ObjectIdentifier(child.surface): "t2"]
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        workspace.tabs.removeFirst()

        c.apply([workspace], on: nil, address: address, detach: { _ in })
        drainMainQueue()

        XCTAssertEqual(c.tabOrderForTesting, [staying], "the child's tab closed with its parent")
        XCTAssertFalse((child.surface as? RecordingSurface)?.terminated ?? true)
    }

    func test_aTabAddedElsewhereFromAnotherStoreStartsFresh_neverReattachingAnAddressTheRestoreDropped() throws {
        let c = makeWindow()
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        workspace.tabs.append(
            LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: "t9")),
                drawers: LayoutDocument.Drawers(), floats: [], recipe: nil))
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: [workspace], core: "another-store"), live: [], core: "this-store",
            views: [], configs: [])
        let gaining = try XCTUnwrap(restore.windows.flatMap(\.workspaces).first)

        c.apply([workspace], on: nil, gaining: [workspace.key: gaining], address: address, detach: { _ in })

        XCTAssertEqual(c.tabOrderForTesting.count, 2)
        XCTAssertFalse(c.awaitsReattach(to: "t9"), "the restore started this pane fresh")
    }

    func test_anActiveTabReplacedElsewhereHandsTheSelectionToTheTabThatTookItsPlace() throws {
        let c = makeWindow()
        c.newTabForTesting()
        c.selectTabForTesting(index: 0)
        let replaced = c.tabOrderForTesting[0]
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        let arriving = LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: nil)),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
        workspace.tabs[0] = arriving

        c.apply([workspace], on: nil, address: address, detach: { _ in })

        XCTAssertFalse(c.tabOrderForTesting.contains(replaced))
        let active = try XCTUnwrap(c.activeTabIDForTesting)
        XCTAssertEqual(c.controllerForTesting(tab: active)?.key, arriving.key)
        XCTAssertEqual(c.tabOrderForTesting.first, active)
    }
}
