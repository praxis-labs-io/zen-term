import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
final class SidebarUpdateButtonTests: XCTestCase {
    private let release = UpdateEntryPoint(
        .available(AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)))
    private let critical = UpdateEntryPoint(
        .ready(AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)))
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private var originalDockMemory: SidebarDockMemory!
    private var container: NSView!
    private var sidebars: [SidebarController] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalDockMemory = SidebarDockMemory.shared
        SidebarDockMemory.shared = SidebarDockMemory(defaults: try TemporaryDefaults.make())
        Motion.isReduceMotionEnabled = { true }
        container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    }

    override func tearDownWithError() throws {
        for sidebar in sidebars { sidebar.shutdown() }
        sidebars = []
        container = nil
        SidebarDockMemory.shared = originalDockMemory
        Motion.isReduceMotionEnabled = originalReduceMotion
        try super.tearDownWithError()
    }

    private func makeSidebar(docked: Bool) -> SidebarController {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        let sidebar = SidebarController(
            onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
            onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: docked,
            revealClock: ManualClock())
        sidebars.append(sidebar)
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tabBar)
        sidebar.install(in: container, besideTabBar: tabBar)
        return sidebar
    }

    func test_collapsed_theButtonShowsOnlyWithAnEntry() {
        let sidebar = makeSidebar(docked: false)
        let button = sidebar.updateButtonForTesting
        XCTAssertTrue(button.isHidden, "no update, no button")

        sidebar.setUpdateEntry(release)
        XCTAssertFalse(button.isHidden)

        sidebar.setUpdateEntry(nil)
        XCTAssertTrue(button.isHidden)
    }

    func test_docked_showsNoButton() {
        let sidebar = makeSidebar(docked: true)

        sidebar.setUpdateEntry(release)

        XCTAssertTrue(sidebar.updateButtonForTesting.isHidden, "docked, the card in the sidebar carries the update")
    }

    func test_docking_putsTheButtonAway() {
        let sidebar = makeSidebar(docked: false)
        sidebar.setUpdateEntry(release)

        sidebar.toggle(holding: [], in: container)

        XCTAssertTrue(sidebar.isDocked, "premise: docked")
        XCTAssertTrue(sidebar.updateButtonForTesting.isHidden)
    }

    func test_theButton_speaksForTheCard_andWarnsOfASecurityUpdate() {
        let sidebar = makeSidebar(docked: false)
        let button = sidebar.updateButtonForTesting

        sidebar.setUpdateEntry(release)
        XCTAssertEqual(button.activityDotForTesting.state, .live)
        XCTAssertEqual(button.accessibilityLabel(), release?.accessibilityLabel)

        sidebar.setUpdateEntry(critical)
        XCTAssertEqual(button.activityDotForTesting.state, .warning)
        XCTAssertEqual(button.accessibilityLabel(), critical?.accessibilityLabel)
    }
}
