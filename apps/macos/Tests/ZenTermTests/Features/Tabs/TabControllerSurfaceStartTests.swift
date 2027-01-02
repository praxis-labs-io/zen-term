import AppKit
import LayoutKit
import ServerKit
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class TabControllerSurfaceStartTests {
    private var spawned: [RecordingSurface] = []
    private var starts: [(surface: TerminalSurface, id: SurfaceID)] = []
    private var controller: TabController?

    isolated deinit {
        controller?.shutdown(by: .agent)
    }

    private func makeController() -> TabController {
        let controller = TabController(
            initialCWD: nil,
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startSurface: { [weak self] surface, id, _, _ in self?.starts.append((surface, id)) })
        self.controller = controller
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    @Test func panesAndDrawersStartThroughTheTabsStart_withTheirOwnSurfaceIDs() {
        let controller = makeController()
        var registered: [SurfaceID] = []
        controller.onSurfacesRegistered = { registered += $0 }

        controller.start()
        controller.view.layoutSubtreeIfNeeded()
        controller.split(.vertical)
        controller.toggleDrawer(.bottom)
        controller.toggleDrawer(.right)

        #expect(starts.count == 4)
        #expect(Set(starts.map(\.id)) == Set(registered))
        #expect(spawned.allSatisfy { $0.startCount == 0 }, "nothing may start a surface behind the tab's back")
    }

    @Test(arguments: [DrawerEdge.bottom, .right])
    func auxiliaryDrawerStartsHiddenAndFocusRevealsTheSameSurface(_ edge: DrawerEdge) throws {
        let controller = makeController()
        controller.start()
        let folder = URL(fileURLWithPath: "/tmp/project", isDirectory: true)

        controller.startDrawer(edge, command: "printf ZEN_932", cwd: folder)
        let drawer = try #require(controller.drawerHandle(edge))
        let id = try #require(drawer.surfaceID)
        #expect(controller.isOnScreen(id) == false)
        #expect(NavRegistry.shared.isLive(token: drawer.token))
        #expect(starts.count == 2)

        controller.startDrawer(edge, command: nil, cwd: nil)
        controller.focus(surface: id)
        #expect(controller.isOnScreen(id))
        #expect(controller.focusedSurfaceID == id)
        #expect(controller.drawerHandle(edge)?.token == drawer.token)
        #expect(starts.count == 2)
    }

    @Test(arguments: [DrawerEdge.bottom, .right])
    func auxiliaryDrawerFailureReleasesTheSlotAndToken(_ edge: DrawerEdge) throws {
        let controller = makeController()
        var failedToken: Int?
        controller.start()

        controller.startDrawer(edge, command: "echo failed", cwd: nil) { surface, _, config, _ in
            failedToken = config.environment[NavSocketServer.paneTokenKey].flatMap(Int.init)
            surface.delegate?.surfaceDidFailToStart(surface)
        }

        let token = try #require(failedToken)
        #expect(controller.drawerHandle(edge) == nil)
        #expect(!NavRegistry.shared.isLive(token: token))
        controller.startDrawer(edge, command: nil, cwd: nil)
        #expect(controller.drawerHandle(edge)?.token != token)
    }

    @Test func panesAndDrawers_startOnTheWorkspacesMachine_inTheTabsFolder() {
        let folder = URL(fileURLWithPath: "/Users/drew/code/app", isDirectory: true)
        let air = ShellMachine.machine("air", MachineFacts(home: "/Users/drew", shell: ["/bin/zsh"], integration: nil))
        var configs: [TerminalSurfaceConfig] = []
        let controller = TabController(
            initialCWD: folder, machine: { air },
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startSurface: { _, _, config, _ in configs.append(config) })
        self.controller = controller
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.view.layoutSubtreeIfNeeded()

        controller.start()
        controller.toggleDrawer(.bottom)
        controller.toggleDrawer(.right)

        #expect(configs.map(\.machine) == ["air", "air", "air"])
        #expect(configs.map(\.workingDirectory) == [folder, folder, folder])
        #expect(configs.map(\.command) == ["/bin/zsh", "/bin/zsh", "/bin/zsh"])
    }

    @Test func aSplitBesideThePaneShowingAnAddress_startsWithTheTokenItRestores() throws {
        let controller = makeController()
        controller.start()
        controller.view.layoutSubtreeIfNeeded()
        let first = try #require(controller.paneHandles.first)
        let addressOf = { (surface: TerminalSurface) in surface === first.surface ? "air/t3" : nil }
        let shown = try #require(controller.treePane(showing: "air/t3", of: addressOf))
        let restored = 9_400_000 + Int.random(in: 0..<100_000)

        let result = controller.split(pane: shown.token, axis: .vertical, command: nil, cwd: nil, restoring: restored)

        #expect(result == .opened(token: restored))
        #expect(starts.count == 2)
        #expect(controller.treePane(showing: "air/t4", of: addressOf) == nil)
    }

    @Test func aTreeTakingTheTerminalAFloatShows_takesTheFloatsLiveSurface_underItsToken() throws {
        let controller = makeController()
        controller.start()
        controller.view.layoutSubtreeIfNeeded()
        let tree = try #require(controller.paneHandles.first)
        _ = controller.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 800, height: 500))
        let float = try #require(controller.paneHandles.first { $0.location == .float })
        let addressOf = { (surface: TerminalSurface) -> String? in
            surface === tree.surface ? "air/t1" : surface === float.surface ? "air/t9" : nil
        }
        let split = LayoutDocument.Tab(
            key: controller.key, name: nil,
            panes: .split(
                axis: .vertical, ratio: 0.5, a: .leaf(LayoutDocument.Terminal(cwd: nil, terminal: "air/t1")),
                b: .leaf(LayoutDocument.Terminal(cwd: nil, terminal: "air/t9"))),
            drawers: LayoutDocument.Drawers(bottom: nil, right: nil), floats: [])
        let transit = LayoutTransit()
        let before = starts.count
        var detached: [TerminalSurface] = []
        transit.hold(try #require(controller.release(only: float.token)), as: .terminal("air/t9"))

        controller.apply(
            split, floatArea: NSSize(width: 800, height: 500), transit: transit, address: addressOf,
            detach: { detached += $0 }, reattaching: { $0 }, adopting: { $0 })

        #expect(detached.isEmpty)
        #expect(starts.count == before, "the split's pane started again")
        #expect(!controller.paneHandles.contains { $0.location == .float }, "the float stayed open beside the split")
        let docked = try #require(controller.treePane(showing: "air/t9", of: addressOf))
        #expect(docked.surface === float.surface)
        #expect(docked.token == float.token)
        #expect(docked.surfaceID == float.surfaceID)
    }

    @Test func aTabWhoseLastPaneLeft_fillsItsTree_whenTheDocumentNamesAPaneWithNoTerminalYet() throws {
        let controller = makeController()
        controller.start()
        let last = try #require(controller.paneHandles.first)
        let left = try #require(controller.release(only: last.token))
        defer { left.content.end(by: .agent) }
        let before = starts.count

        controller.apply(
            LayoutDocument.Tab(
                key: controller.key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: nil)),
                drawers: LayoutDocument.Drawers(), floats: []),
            floatArea: NSSize(width: 800, height: 500), address: { _ in nil }, detach: { _ in },
            reattaching: { $0 }, adopting: { $0 })

        #expect(starts.count == before + 1, "the tab kept a leaf with nothing in it")
        #expect(controller.paneHandles.count == 1)
    }

    @Test func anotherWritersFloatAndDrawers_openHiddenOnTheirAddresses_once() throws {
        let controller = makeController()
        controller.start()
        controller.view.layoutSubtreeIfNeeded()
        let tree = try #require(controller.paneHandles.first)
        let addressOf = { (surface: TerminalSurface) in surface === tree.surface ? "air/t1" : nil }
        let helper = 9_500_000 + Int.random(in: 0..<100_000)
        let tab = LayoutDocument.Tab(
            key: controller.key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: nil, terminal: "air/t1")),
            drawers: LayoutDocument.Drawers(
                bottom: LayoutDocument.Terminal(cwd: nil, terminal: "air/t7"),
                right: LayoutDocument.Terminal(cwd: nil, terminal: "air/t1")),
            floats: [
                LayoutDocument.Float(
                    pane: LayoutDocument.Terminal(
                        cwd: nil, terminal: "air/t452", pane: helper,
                        record: LayoutDocument.Record(name: "zen-1207", parent: 3083, outlivesParent: false)))
            ])
        var reattached: [String?] = []
        var adopted: [String?] = []
        let reattaching = { (terminal: LayoutDocument.Terminal) in
            reattached.append(terminal.terminal)
            return terminal
        }
        let adopting = { (terminal: LayoutDocument.Terminal) in
            adopted.append(terminal.terminal)
            return terminal
        }
        let before = starts.count

        controller.apply(
            tab, floatArea: NSSize(width: 800, height: 500), address: addressOf, detach: { _ in },
            reattaching: reattaching, adopting: adopting)

        #expect(adopted == ["air/t7", "air/t452"], "a terminal the tab shows opened twice, or one never opened")
        #expect(reattached.isEmpty, "a float or drawer gone from the server would start a fresh shell")
        #expect(starts.count == before + 2)
        let float = try #require(controller.paneHandles.first { $0.location == .float })
        #expect(float.token == helper, "the float took a new id")
        #expect(float.record.name == "zen-1207" && float.record.parent == 3083, "the float lost its parent row")
        #expect(controller.paneHandles.contains { $0.drawer == .bottom })
        #expect(!controller.paneHandles.contains { $0.drawer == .right }, "a drawer opened on a tree pane's terminal")
        #expect(!controller.overlayState.isBottomOpen, "another writer's drawer opened showing")

        let drawer = try #require(controller.paneHandles.first { $0.drawer == .bottom })
        let attached = { (surface: TerminalSurface) -> String? in
            surface === drawer.surface ? "air/t7" : surface === float.surface ? "air/t452" : addressOf(surface)
        }
        controller.apply(
            tab, floatArea: NSSize(width: 800, height: 500), address: attached, detach: { _ in },
            reattaching: reattaching, adopting: adopting)
        #expect(starts.count == before + 2, "a second apply of the same tab opened another float or drawer")
    }

    @Test func anAdoptedSplit_findsItsPaneOnlyInTheTabItsZenTabNames() throws {
        let named = makeController()
        named.start()
        let other = TabController(initialCWD: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        defer { other.shutdown(by: .agent) }
        other.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        other.start()
        let namedPane = try #require(named.paneHandles.first)
        let otherPane = try #require(other.paneHandles.first)
        let addressOf = { (surface: TerminalSurface) -> String? in
            surface === namedPane.surface ? "air/t4" : surface === otherPane.surface ? "air/t3" : nil
        }
        func orphan(beside address: String) -> LayoutRestore.Orphan {
            LayoutRestore.Orphan(
                terminal: LayoutDocument.Terminal(cwd: nil, terminal: "air/t9"), workspace: nil, tab: named.key,
                placement: .beside(address, .right), machineID: "air-core")
        }

        #expect(orphan(beside: "air/t3").splitTarget(among: [other, named], addressOf: addressOf) == nil)
        let found = orphan(beside: "air/t4").splitTarget(among: [other, named], addressOf: addressOf)
        #expect(found?.tab === named)
        #expect(found?.pane.token == namedPane.token)
    }

    @Test func aDrawersLinkState_reachesItsHeader() throws {
        let controller = makeController()
        controller.start()
        controller.toggleDrawer(.bottom)
        let drawer = try #require(spawned.last)

        drawer.delegate?.surface(drawer, linkStateDidChange: .reconnecting)

        let ancestors: [NSView] = sequence(first: drawer.view, next: { $0.superview }).map { $0 }
        let host = try #require(ancestors.compactMap { $0 as? PanelHostView }.first)
        #expect(host.header?.nameForTesting == "Reconnecting")
    }

    @Test func aDrawersSizeOwner_reachesItsHeader() throws {
        let controller = makeController()
        controller.start()
        controller.toggleDrawer(.bottom)
        let drawer = try #require(spawned.last)

        drawer.delegate?.surface(drawer, sizeOwnerDidChange: .machine("air"))

        let ancestors: [NSView] = sequence(first: drawer.view, next: { $0.superview }).map { $0 }
        let host = try #require(ancestors.compactMap { $0 as? PanelHostView }.first)
        #expect(host.header?.nameForTesting == "Sized by air")
    }

    @Test func aPaneRetriedAfterAFailedStart_goesThroughTheTabsStartAgain() throws {
        let controller = makeController()
        var retry: (() -> Void)?
        controller.onPaneStartFailed = { again, _ in retry = again }
        controller.start()
        let pane = try #require(spawned.first)

        pane.delegate?.surfaceDidFailToStart(pane)
        let again = try #require(retry)
        again()

        #expect(starts.count == 2)
        #expect(starts.first?.id == starts.last?.id)
        #expect(pane.startCount == 0)
    }
}
