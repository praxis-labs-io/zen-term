import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class WorkspaceControllerTests: XCTestCase {
    private var built: [TabController] = []

    override func tearDown() {
        for controller in built { controller.shutdown(by: .agent) }
        built = []
        super.tearDown()
    }

    private func makeWorkspace(firstTab: TabID = TabID(1)) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: false, name: "Workspace 1", folder: URL(fileURLWithPath: "/tmp"),
            firstTab: firstTab)
    }

    private func makeController() -> TabController {
        let controller = TabController(initialCWD: nil, makeSurface: { RecordingSurface() })
        built.append(controller)
        return controller
    }

    func test_anUnnamedWorkspaceReadsItsTerminalsFolder_butNotAPagesFolder() {
        let opener = FileManager.default.temporaryDirectory.appendingPathComponent("scratchpad-\(UUID().uuidString)")
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: false, name: nil, folder: URL(fileURLWithPath: "/work/app"),
            firstTab: TabID(1))
        let terminal = TabController(
            initialCWD: URL(fileURLWithPath: "/work/terminal"), makeSurface: { RecordingSurface() })
        built.append(terminal)
        workspace.setController(terminal, for: TabID(1))
        XCTAssertEqual(workspace.name, "terminal")

        let page = TabController(
            initialCWD: opener, initialPage: PageLaunch(address: "report.html", record: PaneRecord()),
            makeSurface: { RecordingSurface() })
        built.append(page)
        workspace.append(TabID(2))
        workspace.setController(page, for: TabID(2))
        workspace.select(TabID(2))

        XCTAssertTrue(page.focusesPage)
        XCTAssertEqual(workspace.name, "app")
    }

    func test_startsWithItsFirstTabActive() {
        let workspace = makeWorkspace()

        XCTAssertEqual(workspace.tabIDs, [TabID(1)])
        XCTAssertEqual(workspace.activeID, TabID(1))
    }

    func test_appendLeavesTheActiveTabActive() {
        let workspace = makeWorkspace()

        workspace.append(TabID(2))

        XCTAssertEqual(workspace.tabIDs, [TabID(1), TabID(2)])
        XCTAssertEqual(workspace.activeID, TabID(1))
    }

    func test_setControllerFilesItAndSeedsItsTitle() {
        let workspace = makeWorkspace()
        let controller = makeController()
        controller.pinnedTitle = "editor"

        workspace.setController(controller, for: TabID(1))

        XCTAssertTrue(workspace.controller(TabID(1)) === controller)
        XCTAssertTrue(workspace.activeController === controller)
        XCTAssertEqual(workspace.title(TabID(1)), "editor")
    }

    func test_setControllerOverwritesAReplacedTabInPlace() {
        let workspace = makeWorkspace()
        workspace.setController(makeController(), for: TabID(1))
        let replacement = makeController()
        replacement.pinnedTitle = "worktree"

        workspace.setController(replacement, for: TabID(1))

        XCTAssertEqual(workspace.tabIDs, [TabID(1)])
        XCTAssertTrue(workspace.controller(TabID(1)) === replacement)
        XCTAssertEqual(workspace.title(TabID(1)), "worktree")
    }

    func test_selectMovesTheActiveTab() {
        let workspace = makeWorkspace()
        workspace.append(TabID(2))

        workspace.select(TabID(2))

        XCTAssertEqual(workspace.activeID, TabID(2))
    }

    func test_moveReordersAndKeepsTheActiveTabActive() {
        let workspace = makeWorkspace()
        workspace.append(TabID(2))
        workspace.append(TabID(3))
        workspace.select(TabID(2))

        XCTAssertTrue(workspace.move(TabID(3), by: -2))

        XCTAssertEqual(workspace.tabIDs, [TabID(3), TabID(1), TabID(2)])
        XCTAssertEqual(workspace.activeID, TabID(2))
    }

    func test_aReleasedTabArrivesAtTheEndOfTheOtherBar_withTheSameControllerAndTitle() {
        let source = makeWorkspace()
        let target = makeWorkspace(firstTab: TabID(2))
        source.append(TabID(3))
        let controller = makeController()
        controller.pinnedTitle = "editor"
        source.setController(controller, for: TabID(3))

        let released = source.release(TabID(3))
        released.map { target.receive($0, as: TabID(3)) }

        XCTAssertEqual(source.tabIDs, [TabID(1)])
        XCTAssertNil(source.controller(TabID(3)))
        XCTAssertEqual(target.tabIDs, [TabID(2), TabID(3)])
        XCTAssertEqual(target.activeID, TabID(2))
        XCTAssertTrue(target.controller(TabID(3)) === controller)
        XCTAssertEqual(target.title(TabID(3)), "editor")
    }

    func test_closeDropsTheTabAndItsController() {
        let workspace = makeWorkspace()
        workspace.setController(makeController(), for: TabID(1))
        workspace.append(TabID(2))
        workspace.setController(makeController(), for: TabID(2))

        XCTAssertTrue(workspace.close(TabID(2)))

        XCTAssertEqual(workspace.tabIDs, [TabID(1)])
        XCTAssertNil(workspace.controller(TabID(2)))
        XCTAssertNil(workspace.title(TabID(2)))
    }

    func test_closingTheLastTabReportsTheWorkspaceEmpty() {
        let workspace = makeWorkspace()
        workspace.setController(makeController(), for: TabID(1))

        XCTAssertFalse(workspace.close(TabID(1)))

        XCTAssertTrue(workspace.tabIDs.isEmpty)
        XCTAssertNil(workspace.activeID)
        XCTAssertNil(workspace.activeController)
    }

    func test_allSurfacesSpansEveryTab() {
        let workspace = makeWorkspace()
        workspace.setController(makeController(), for: TabID(1))
        workspace.append(TabID(2))
        workspace.setController(makeController(), for: TabID(2))
        workspace.controller(TabID(1))?.start()
        workspace.controller(TabID(2))?.start()

        XCTAssertEqual(workspace.allSurfaces.count, 2)
    }

    func test_shutdownTerminatesEveryTabItHolds() {
        let workspace = makeWorkspace()
        let first = makeController()
        let second = makeController()
        workspace.setController(first, for: TabID(1))
        workspace.append(TabID(2))
        workspace.setController(second, for: TabID(2))
        first.start()
        second.start()
        let surfaces = workspace.allSurfaces.compactMap { $0 as? RecordingSurface }
        XCTAssertEqual(surfaces.count, 2)

        workspace.shutdown(by: .agent)

        XCTAssertTrue(surfaces.allSatisfy(\.terminated))
        XCTAssertNil(workspace.controller(TabID(1)))
        XCTAssertNil(workspace.controller(TabID(2)))
    }
}
