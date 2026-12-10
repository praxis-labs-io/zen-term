import AppKit
import LayoutKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutCaptureTests: WindowTestCase {
    private var spawned: [RecordingSurface] = []
    private var controller: WindowController?
    private var changes = 0

    override func setUp() {
        super.setUp()
        spawned = []
        changes = 0
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDown() {
        TerminalSurfaceFactory.makeOverride = nil
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        super.tearDown()
    }

    private func makeController(cwd: URL) -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: cwd)
        controller = c
        c.onLayoutChanged = { [weak self] in self?.changes += 1 }
        c.mountAndStart()
        return c
    }

    private func address(_ surface: TerminalSurface) -> String? {
        spawned.firstIndex { $0 === surface }.map { "t\($0)" }
    }

    func test_theLayoutFollowsTheTabsPanesAndDrawers() throws {
        let folder = try makeTempDir()
        let c = makeController(cwd: folder)
        c.handle(.splitVertical)
        c.handle(.toggleBottomDrawer)
        spawned.last?.currentDirectory = folder
        c.newTabForTesting()
        c.renameTab(try XCTUnwrap(c.tabOrderForTesting.last), to: "Logs")

        let workspaces = c.layout(address: address)

        let workspace = try XCTUnwrap(workspaces.first)
        XCTAssertEqual(workspaces.count, 1)
        XCTAssertFalse(workspace.configured)
        XCTAssertEqual(workspace.tabs.map(\.name), [nil, "Logs"])
        let first = workspace.tabs[0]
        guard case .split(let axis, let ratio, .leaf(let a), .leaf(let b)) = first.panes else {
            return XCTFail("the split tab saved \(first.panes)")
        }
        XCTAssertEqual(axis, .vertical)
        XCTAssertEqual(ratio, 0.5, accuracy: 0.01)
        XCTAssertEqual([a.cwd, b.cwd], [folder.path, folder.path])
        XCTAssertEqual([a.terminal, b.terminal], ["t0", "t1"])
        XCTAssertEqual(first.drawers.bottom, LayoutDocument.Terminal(cwd: folder.path, terminal: "t2"))
        XCTAssertEqual([a.pane, b.pane], [nil, nil], "a pane's token went into the document")
        let view = try XCTUnwrap(c.layoutView(address: address).workspaces.first)
        XCTAssertEqual(view.activeTab, workspace.tabs[1].key)
        XCTAssertEqual(view.tabs.map(\.key), workspace.tabs.map(\.key))
        XCTAssertEqual(view.tabs.first?.focusedPane, "t1", "the split's focused pane is not saved by its address")
        XCTAssertEqual(
            c.layout(address: address).first?.tabs.map(\.key), workspace.tabs.map(\.key), "a tab key changed")
        XCTAssertNil(first.drawers.right)
        XCTAssertEqual(c.layout(address: address).first?.key, workspace.key, "the workspace key changed")
    }

    func test_aPaneSplitOrFolderChangeSignalsALayoutChange() throws {
        let folder = try makeTempDir()
        let c = makeController(cwd: folder)
        changes = 0

        c.handle(.splitVertical)
        XCTAssertGreaterThan(changes, 0, "a split did not signal")

        changes = 0
        let unfocused = try XCTUnwrap(spawned.first)
        unfocused.delegate?.surface(unfocused, cwdDidChange: folder.appendingPathComponent("sub"))
        XCTAssertGreaterThan(changes, 0, "a folder change in an unfocused pane did not signal")
        guard case .split(_, _, .leaf(let a), _) = try XCTUnwrap(c.layout(address: address).first).tabs[0].panes
        else { return XCTFail("no split") }
        XCTAssertEqual(a.cwd, folder.appendingPathComponent("sub").path)

        changes = 0
        c.handle(.toggleBottomDrawer)
        XCTAssertGreaterThan(changes, 0, "opening a drawer did not signal")

        changes = 0
        c.newTabForTesting()
        XCTAssertGreaterThan(changes, 0, "a new tab did not signal")

        changes = 0
        c.closeTabForTesting(index: 1)
        XCTAssertGreaterThan(changes, 0, "closing a tab did not signal")
    }

    func test_aFloatPanesFolderChangeSignalsALayoutChange() throws {
        let folder = try makeTempDir()
        let c = makeController(cwd: folder)
        let tab = try XCTUnwrap(c.tabOrderForTesting.first)
        XCTAssertNotNil(c.openFloatPane(in: tab, running: nil, cwd: folder))
        let float = try XCTUnwrap(spawned.last)
        changes = 0

        let moved = folder.appendingPathComponent("sub")
        float.currentDirectory = moved
        float.delegate?.surface(float, cwdDidChange: moved)

        XCTAssertGreaterThan(changes, 0, "a float pane's folder change did not signal")
        XCTAssertEqual(c.layout(address: address).first?.tabs[0].floats.map(\.pane.cwd), [moved.path])
    }
}
