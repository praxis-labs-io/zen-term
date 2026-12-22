import AppKit
import LayoutKit
import PageKit
import PaneKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// A pane leaves a row of a, b and c for a tab that holds x.
@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabPaneTransferTests {
    private let source = MountedTab(size: NSSize(width: 2000, height: 1000))
    private let target = MountedTab(size: NSSize(width: 2000, height: 1000))

    init() {
        source.tab.split(.vertical)
        source.tab.split(.vertical)
        source.settle()
    }

    isolated deinit {
        source.shutdown()
        target.shutdown()
    }

    private func address(_ surface: TerminalSurface) -> String? {
        let named = Array(zip(["a", "b", "c"], source.spawned)) + Array(zip(["x", "y"], target.spawned))
        return named.first { $1 === surface }?.0
    }

    private func token(_ name: String, in tab: TabController) throws -> Int {
        try #require(tab.treePane(showing: name, of: address)?.token)
    }

    private func tiled(_ tab: TabController) -> [String] {
        tab.layout(address: address).panes.terminals.compactMap(\.terminal)
    }

    private func move(_ name: String) throws -> Int {
        let token = try token(name, in: source.tab)
        let moved = try #require(source.tab.release(pane: token))
        #expect(target.tab.receive(moved.pane, floats: moved.floats))
        source.settle()
        target.settle()
        return token
    }

    @Test func aMovedTerminalIsTheSameSurface_stillRunning_underItsTokenAtTheEndOfTheRootRun() throws {
        let surface = source.spawned[1]
        let id = try #require(source.tab.treePane(showing: "b", of: address)?.surfaceID)
        source.tab.updateRecord(pane: try token("b", in: source.tab)) { $0.name = "tests" }

        let token = try move("b")

        #expect(tiled(source.tab) == ["a", "c"])
        #expect(tiled(target.tab) == ["x", "b"])
        let arrived = try #require(target.tab.treePane(showing: "b", of: address))
        #expect(arrived.surface === surface)
        #expect(arrived.token == token)
        #expect(arrived.surfaceID == id)
        #expect(arrived.record.name == "tests")
        #expect(!surface.terminated)
        #expect(surface.startCount == 1)
        #expect(source.spawned.count == 3)
        #expect(target.spawned.count == 1)
        #expect(surface.view.isDescendant(of: target.tab.view))
        #expect(NavRegistry.shared.isLive(token: token))
    }

    @Test func theMovedPaneAnswersToTheTabItJoined() throws {
        let surface = source.spawned[1]
        var exited: [TerminalSurface] = []
        target.tab.onSurfaceExited = { exited.append($0) }
        _ = try move("b")

        surface.delegate?.surfaceDidExit(surface, code: 0)

        #expect(exited.count == 1)
        #expect(tiled(target.tab) == ["x"])
        #expect(tiled(source.tab) == ["a", "c"])
    }

    @Test func focusStaysInTheTargetTab_andTheSourceFocusesAPaneItKept() throws {
        source.tab.focusPane(token: try token("b", in: source.tab))
        let x = try token("x", in: target.tab)

        _ = try move("b")

        #expect(target.tab.focusedTiledPane == x)
        let kept = [try token("a", in: source.tab), try token("c", in: source.tab)]
        #expect(source.tab.focusedTiledPane.map(kept.contains) == true)
    }

    @Test func aMovedPageIsTheSamePage_withTheRecordItHad() throws {
        let anchor = try token("c", in: source.tab)
        let launch = PageLaunch(address: "about:blank", record: PaneRecord(name: "spec", parent: anchor))
        let opened = try #require(source.tab.openPage(launch, beside: anchor, toward: .down, cwd: nil))
        source.settle()
        let page = try #require(source.tab.pageHandles.first?.page)

        let moved = try #require(source.tab.release(pane: opened))
        #expect(target.tab.receive(moved.pane, floats: moved.floats))

        #expect(source.tab.pageHandles.isEmpty)
        let arrived = try #require(target.tab.pageHandles.first)
        #expect(arrived.page === page)
        #expect(arrived.token == opened)
        #expect(arrived.record == launch.record)
        #expect(page.view.isDescendant(of: target.tab.view))
    }

    @Test func anAgentsFloatsFollowItsPane_andAnotherPanesFloatStays() throws {
        let agent = try token("b", in: source.tab)
        let helper = source.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        let nested = source.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        let other = source.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        source.tab.updateRecord(pane: helper) { $0.parent = agent }
        source.tab.updateRecord(pane: nested) { $0.parent = helper }
        let bystander = try token("a", in: source.tab)
        source.tab.updateRecord(pane: other) { $0.parent = bystander }
        let floats = { (tab: TabController) in tab.paneHandles.filter { $0.location == .float }.map(\.token) }

        _ = try move("b")

        #expect(floats(target.tab) == [helper, nested])
        #expect(floats(source.tab) == [other])
        #expect(source.spawned.allSatisfy { !$0.terminated })
        #expect(target.tab.paneHandles.first { $0.token == nested }?.record.parent == helper)
    }

    @Test func aMoveEndsFocusModeInTheTabItLeaves_andAZoomedTargetRefuses() throws {
        source.tab.focusPane(token: try token("c", in: source.tab))
        source.tab.toggleZoom()
        source.settle()
        try #require(source.tab.isZoomed)

        _ = try move("b")

        #expect(!source.tab.isZoomed)
        #expect(!target.tab.isZoomed)
        #expect(target.tab.arrivalRefusal == nil)
        target.tab.toggleZoom()
        target.settle()
        #expect(target.tab.arrivalRefusal == .focusMode)
    }

    @Test func aTargetWithNoRoomAtTheFloorRefuses() {
        #expect(target.tab.arrivalRefusal == nil)

        target.resize(to: NSSize(width: 500, height: 1000))

        #expect(target.tab.arrivalRefusal == .tooSmall)
    }

    @Test func theMainPaneLeavingLeavesItsTabWithNoMainPane_andArrivesAsAnOrdinaryPane() throws {
        let recipe = TabController(
            initialCWD: nil, initialCommand: PaneProgram(command: "npm start"),
            makeSurface: { RecordingSurface() })
        recipe.takeRecipe(Workspace.Tab(name: "dev"), at: 0)
        recipe.view.frame = NSRect(x: 0, y: 0, width: 2000, height: 1000)
        recipe.start()
        recipe.split(.vertical)
        defer { recipe.shutdown(by: .agent) }
        let main = try #require(recipe.paneHandles.map(\.token).first { recipe.isMainPane(token: $0) })
        try #require(recipe.layout(address: { _ in nil }).recipe?.mainPane == 0)

        let moved = try #require(recipe.release(pane: main))
        #expect(target.tab.receive(moved.pane, floats: moved.floats))

        #expect(recipe.layout(address: { _ in nil }).recipe == LayoutDocument.Recipe(tab: 0, mainPane: nil))
        #expect(!target.tab.isMainPane(token: main))
        #expect(target.tab.layout(address: { _ in nil }).recipe == nil)
    }

    @Test func theLastPaneLeavesItsTabHoldingNothingToEnd() throws {
        let x = try token("x", in: target.tab)
        let surface = target.spawned[0]

        let moved = try #require(target.tab.release(pane: x))
        #expect(source.tab.receive(moved.pane, floats: moved.floats))
        target.tab.shutdown(by: .agent)

        #expect(!surface.terminated)
        #expect(NavRegistry.shared.isLive(token: x))
        #expect(tiled(source.tab) == ["a", "b", "c", "x"])
    }
}
