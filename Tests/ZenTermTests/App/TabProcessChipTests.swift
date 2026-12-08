import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class TabProcessChipTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private let originalPresence = WindowController.isPresent

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func chipProcess(in c: WindowController) throws -> ProcessIcon? {
        let tabBar = try XCTUnwrap(descendants(of: c.containerForTesting).compactMap { $0 as? TabBarView }.first)
        return try XCTUnwrap(tabBar.chipsForTesting.first).processBadgeForTesting?.process
    }

    func test_aTabInTheHomeFolder_isNamedForTheUser_neverATilde() throws {
        let c = makeWindow()
        let pane = try XCTUnwrap(spawned.first)
        pane.currentDirectory = URL(fileURLWithPath: NSHomeDirectory())

        c.pollTitlesForTesting()

        XCTAssertEqual(c.tabTitlesForTesting.first, NSUserName())
        XCTAssertFalse(c.tabTitlesForTesting.contains { $0.contains("~") })
    }

    func test_aProgramOnAnotherMachine_namesTheChipHeaderAndListing() throws {
        let c = makeWindow()
        let pane = try XCTUnwrap(spawned.first)
        let remote = ForegroundProgram(pid: 999_999, name: "nvim", argv: ["nvim", "notes.md"])
        XCTAssertNotEqual(kill(remote.pid, 0), 0, "precondition: no process on this Mac holds the pid")

        pane.foreground = remote
        c.pollTitlesForTesting()

        XCTAssertEqual(try chipProcess(in: c)?.name, "Neovim")
        let host = try XCTUnwrap(descendants(of: c.containerForTesting).compactMap { $0 as? PanelHostView }.first)
        XCTAssertEqual(host.shownHeaderForTesting?.nameForTesting, "nvim")
        let listed = c.listing().workspaces.flatMap(\.tabs).flatMap(\.panes).first
        XCTAssertEqual(listed?.process, ListResult.Process(pid: 999_999, program: "nvim"))
    }

    func test_aTabReadsItsFocusedPanesTitle_andItsFolderBackAtThePrompt() throws {
        let c = makeWindow()
        let pane = try XCTUnwrap(spawned.first)
        pane.currentDirectory = URL(fileURLWithPath: "/tmp/api", isDirectory: true)
        pane.title = "~/tmp/api"
        c.pollTitlesForTesting()
        XCTAssertEqual(c.tabTitlesForTesting.first, "api", "a path title reads as its folder, never the full path")

        pane.foreground = .job("nvim", "30")
        pane.title = "nvim Sources/App.swift"
        c.pollTitlesForTesting()
        XCTAssertEqual(c.tabTitlesForTesting.first, "nvim Sources/App.swift", "a job reads as the title it runs under")

        pane.foreground = nil
        pane.title = "~/tmp/api"
        c.pollTitlesForTesting()
        XCTAssertEqual(c.tabTitlesForTesting.first, "api")
    }

    func test_aRenamedTab_keepsItsName_whateverRunsInIt() throws {
        let c = makeWindow()
        let pane = try XCTUnwrap(spawned.first)
        let id = try XCTUnwrap(c.activeTabIDForTesting)
        c.renameTab(id, to: "api server")

        pane.foreground = .job("htop", "30")
        c.pollTitlesForTesting()

        XCTAssertEqual(c.tabTitlesForTesting.first, "api server")
    }
}
