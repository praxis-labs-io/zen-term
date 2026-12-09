import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class TabControllerSurfaceStartTests {
    private let originalConfig = GeneralConfig.current
    private var spawned: [RecordingSurface] = []
    private var starts: [(surface: TerminalSurface, id: SurfaceID)] = []
    private var controller: TabController?

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    isolated deinit {
        controller?.shutdown()
        GeneralConfig.setCurrentForTesting(originalConfig)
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
        controller.toggleBottomDrawer()
        controller.toggleRightDrawer()

        #expect(starts.count == 4)
        #expect(Set(starts.map(\.id)) == Set(registered))
        #expect(spawned.allSatisfy { $0.startCount == 0 }, "nothing may start a surface behind the tab's back")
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
        controller.toggleBottomDrawer()
        controller.toggleRightDrawer()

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

    @Test func anAdoptedSplit_findsItsPaneOnlyInTheTabItsZenTabNames() throws {
        let named = makeController()
        named.start()
        let other = TabController(initialCWD: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        defer { other.shutdown() }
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
        controller.toggleBottomDrawer()
        let drawer = try #require(spawned.last)

        drawer.delegate?.surface(drawer, linkStateDidChange: .reconnecting)

        let ancestors: [NSView] = sequence(first: drawer.view, next: { $0.superview }).map { $0 }
        let host = try #require(ancestors.compactMap { $0 as? PanelHostView }.first)
        #expect(host.header?.nameForTesting == "Reconnecting")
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
