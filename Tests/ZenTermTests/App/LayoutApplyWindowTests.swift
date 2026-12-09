import AppKit
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class LayoutApplyWindowTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var addresses: [ObjectIdentifier: String] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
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
        var workspace = try XCTUnwrap(c.layout(address: address).first)
        workspace.tabs.removeFirst()
        var detached: [ObjectIdentifier] = []
        var endedBeforeDetach: Bool?

        c.apply(
            [workspace], on: nil, address: address,
            detach: { surfaces in
                detached += surfaces.map(ObjectIdentifier.init)
                endedBeforeDetach = ended.terminated
            })

        XCTAssertEqual(c.tabOrderForTesting, [staying])
        XCTAssertEqual(detached, [ObjectIdentifier(ended)])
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
}
