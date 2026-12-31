import AppKit
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class CloseCommandTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private var root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-close-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root)
        c.mountAndStart()
        controller = c
        return c
    }

    private func onScreen() -> WindowController {
        let c = makeWindow()
        c.window.makeKeyAndOrderFront(nil)
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func pressButton(_ title: String, in c: WindowController) throws {
        let content = try XCTUnwrap(c.window.contentView)
        let button = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == title })
        button.performClick(nil)
        drainMainQueue()
    }

    private func pressClose(_ c: WindowController) throws {
        try pressButton("Close", in: c)
    }

    private func firstPane() throws -> RecordingSurface {
        try XCTUnwrap(spawned.first)
    }

    func test_theWindowCloseButton_withSomethingRunning_asksFirst() throws {
        let c = onScreen()
        try firstPane().isBusy = true

        c.window.performClose(nil)

        XCTAssertTrue(c.isConfirmOpen)
        XCTAssertTrue(c.window.isVisible, "the window waits on the answer")
        try pressClose(c)
        XCTAssertFalse(c.window.isVisible)
    }

    func test_cmdW_throughTheInterceptor_endsThePaneAsAPersonsClose() throws {
        let c = onScreen()
        let kept = try firstPane()
        c.handle(.command(.splitVertical))
        c.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(spawned.count, 2)
        let closing = try XCTUnwrap(spawned.last, "the split focuses its new pane")
        let keys = KeyInterceptor()
        keys.setKeymap(DefaultShortcuts.map)
        keys.onKeyAction = { c.handle($0) }
        let event = try TypedKey.chord("w", .command, keyCode: 13).event(in: c.window)

        XCTAssertNil(keys.route(event), "⌘W is claimed, not passed to the pane")
        XCTAssertEqual(closing.closer, .user)
        XCTAssertNil(kept.closer)
    }

    func test_closingAnIdleParentWithAChildPage_asksAndClosesOnConfirm() throws {
        let c = onScreen()
        c.handle(.command(.newTab))
        let tab = try XCTUnwrap(c.activeTabIDs.last)
        let parent = try XCTUnwrap(c.firstPaneToken(of: tab))
        let child = try XCTUnwrap(
            c.openPage(
                PageLaunch(address: "", record: PaneRecord(name: "preview", parent: parent)),
                beside: parent, in: tab, toward: .right, cwd: root))
        c.window.contentView?.layoutSubtreeIfNeeded()

        c.handle(.command(.closePane))

        XCTAssertTrue(c.isConfirmOpen)
        XCTAssertNotNil(c.page(token: child))

        try pressButton("Cancel", in: c)
        XCTAssertFalse(c.isConfirmOpen)
        XCTAssertNotNil(c.pane(token: parent))
        XCTAssertNotNil(c.page(token: child))

        c.handle(.command(.closePane))
        XCTAssertTrue(c.isConfirmOpen)
        try pressClose(c)
        drainMainQueue()
        XCTAssertFalse(c.isConfirmOpen)
        XCTAssertNil(c.pane(token: parent))
        XCTAssertNil(c.page(token: child))
    }

    func test_closeOtherTabs_asksOnceForEveryBusyTab_andKeepsTheClickedOne() throws {
        let c = onScreen()
        c.handle(.command(.newTab))
        c.handle(.command(.newTab))
        c.window.contentView?.layoutSubtreeIfNeeded()
        let tabs = c.activeTabIDs
        XCTAssertEqual(tabs.count, 3)
        XCTAssertEqual(c.activeWorkspace.activeID, tabs[2])
        for surface in spawned { surface.isBusy = true }
        let closeOthers = try XCTUnwrap(
            c.tabBar.menuItems(for: tabs[0]).flatMap { $0 }.first { $0.title == "Close Other Tabs" })

        closeOthers.run()
        XCTAssertTrue(c.isConfirmOpen)
        XCTAssertEqual(c.activeTabIDs, tabs, "nothing closes before the answer")

        try pressClose(c)
        XCTAssertFalse(c.isConfirmOpen, "one answer covers both busy tabs")
        XCTAssertEqual(c.activeTabIDs, [tabs[0]])
        XCTAssertEqual(c.activeWorkspace.activeID, tabs[0])
    }
}
