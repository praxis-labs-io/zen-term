import AppKit
import LayoutKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class TabControllerLayoutApplyTests {
    private var spawned: [RecordingSurface] = []
    private var addresses: [ObjectIdentifier: String] = [:]
    private var controller: TabController?

    isolated deinit {
        controller?.shutdown(by: .agent)
    }

    private static func leaf(_ address: String) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: address))
    }

    private static func pair(_ a: String, _ b: String) -> LayoutDocument.Pane {
        .split(axis: .vertical, ratio: 0.5, a: leaf(a), b: leaf(b))
    }

    private func address(_ surface: TerminalSurface) -> String? { addresses[ObjectIdentifier(surface)] }

    private func mountTab(_ panes: LayoutDocument.Pane, mainPane: Int?) throws -> TabController {
        let controller = TabController(
            initialCWD: nil, restoring: panes, mainPane: mainPane,
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startSurface: { _, _, _, _ in })
        self.controller = controller
        controller.recipeTab = 0
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.start()
        controller.view.layoutSubtreeIfNeeded()
        for (surface, terminal) in zip(spawned, panes.terminals) {
            addresses[ObjectIdentifier(surface)] = terminal.terminal
        }
        try #require(
            controller.layout(address: address).panes.terminals.map(\.terminal) == panes.terminals.map(\.terminal))
        try #require(mainPaneMarker(controller) == mainPane)
        return controller
    }

    private func apply(_ panes: LayoutDocument.Pane, mainPane: Int?, to controller: TabController) {
        apply(panes, recipe: LayoutDocument.Recipe(tab: 0, mainPane: mainPane), to: controller)
    }

    private func apply(_ panes: LayoutDocument.Pane, recipe: LayoutDocument.Recipe?, to controller: TabController) {
        controller.apply(
            LayoutDocument.Tab(
                key: controller.key, name: nil, panes: panes, drawers: LayoutDocument.Drawers(), floats: [],
                recipe: recipe),
            floatArea: NSSize(width: 900, height: 600), address: address, detach: { _ in },
            reattaching: { $0 }, adopting: { $0 })
    }

    private func mainPaneMarker(_ controller: TabController) -> Int? {
        controller.layout(address: address).recipe?.mainPane
    }

    @Test func aKeptTabTakesItsMainPaneMarkerFromTheOtherMacsDocument() throws {
        let tab = try mountTab(Self.pair("t1", "t2"), mainPane: 0)

        apply(Self.pair("t1", "t2"), mainPane: 1, to: tab)
        #expect(mainPaneMarker(tab) == 1, "a document that moves only the marker still moves it")

        apply(.split(axis: .horizontal, ratio: 0.5, a: Self.leaf("t1"), b: Self.pair("t2", "t3")), mainPane: 2, to: tab)
        #expect(mainPaneMarker(tab) == 2)

        apply(Self.pair("t1", "t2"), mainPane: 1, to: tab)
        apply(Self.pair("t1", "t2"), recipe: nil, to: tab)
        #expect(mainPaneMarker(tab) == 1, "a writer that holds no recipe for the tab leaves the marker alone")

        apply(Self.pair("t1", "t2"), mainPane: nil, to: tab)
        #expect(mainPaneMarker(tab) == nil, "a document that names no main pane clears the marker")
    }

    @Test func whenTheMainPaneLeaves_theTabKeepsTheMarkerTheDocumentNames_orNoneWhenItNamesNone() throws {
        let tab = try mountTab(Self.pair("t1", "t2"), mainPane: 0)

        apply(Self.leaf("t2"), mainPane: 0, to: tab)
        #expect(mainPaneMarker(tab) == 0)

        apply(Self.leaf("t3"), mainPane: nil, to: tab)
        #expect(mainPaneMarker(tab) == nil)
    }
}
