import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class WebPaneWindowTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var others: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var folder: URL!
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
        folder = FileManager.default.temporaryDirectory.appending(path: "WebPaneWindowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for c in [controller].compactMap(\.self) + others {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controller = nil
        others = []
        spawned = []
        try? FileManager.default.removeItem(at: folder)
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        // swiftlint:disable:next window_controller_in_tests - the wiring of the page commands and the page header
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: folder, pageFolders: nil)
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controller = c
        return c
    }

    private func send(
        _ c: WindowController, _ cmd: ControlCommand, _ args: ControlArgs, caller: Int? = nil
    ) throws -> ControlReply {
        var reply: ControlReply?
        ControlResponder(windows: { [c] + self.others }, keyWindow: { c }).respond(
            to: ControlRequest(
                id: 1, cmd: cmd, args: args, caller: caller.map { ControlCaller(pane: $0, cwd: folder.path) })
        ) { reply = $0 }
        waitUntil(reply != nil, "\(cmd.rawValue) to answer", timeout: 10)
        return try XCTUnwrap(reply)
    }

    private func page(_ c: WindowController, _ cmd: ControlCommand, _ args: ControlArgs, caller: Int? = nil) throws
        -> PageResult
    {
        try XCTUnwrap(try send(c, cmd, args, caller: caller).get() as? PageResult)
    }

    private func file(_ name: String, _ html: String) throws -> URL {
        let file = folder.appending(path: name)
        try html.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func shell(of c: WindowController) throws -> Int {
        try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func listed(_ c: WindowController) throws -> [ListResult.Pane] {
        let view = try XCTUnwrap(try send(c, .view, ControlArgs()).get() as? ViewResult)
        return view.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } }
    }

    private func pageHeader(of c: WindowController) throws -> PaneHeader {
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        let hosts = descendants(try XCTUnwrap(c.window.contentView)).compactMap { $0 as? PanelHostView }
        return try XCTUnwrap(hosts.compactMap(\.header).first { $0.controlsForTesting.contains(.back) })
    }

    private func pageTab(_ c: WindowController, _ token: Int) throws -> TabID {
        try XCTUnwrap(c.pages().first { $0.page.token == token }?.tab)
    }

    private func tab(of token: Int, in c: WindowController) throws -> TabID {
        try XCTUnwrap(c.pane(token: token)?.tab)
    }

    @discardableResult
    private func busyFloat(in tab: TabID, of c: WindowController) throws -> Int {
        let float = try XCTUnwrap(c.openFloatPane(in: tab, running: PaneProgram(command: "btop"), cwd: nil))
        try XCTUnwrap(spawned.last).isBusy = true
        return float
    }

    private func split(_ token: Int, in c: WindowController, parent: Int? = nil, name: String? = nil) throws -> Int {
        let result = c.splitPane(token, in: try tab(of: token, in: c), axis: .vertical, command: nil, cwd: nil)
        guard case .opened(let opened)? = result else {
            return try XCTUnwrap(nil, "no split: \(String(describing: result))")
        }
        c.updateRecord(pane: opened) {
            $0.parent = parent
            $0.name = name
        }
        return opened
    }

    private func refusal(_ reply: ControlReply) -> ControlError? {
        guard case .failure(let error) = reply else { return nil }
        return error
    }

    func test_anAgentOpensReadsMovesAndClosesAPageBesideItsPane() throws {
        let c = makeWindow()
        let caller = try shell(of: c)
        _ = try file("first.html", "<title>First</title><p>First page</p>")
        let second = try file("second.html", "<title>Second</title><p>Second page</p>")

        let opened = try page(
            c, .pageOpen, ControlArgs(dir: .right, name: "spec", address: "first.html"), caller: caller)
        XCTAssertNil(opened.error)
        XCTAssertEqual(opened.title, "First")
        let web = try XCTUnwrap(try listed(c).first { $0.token == opened.pane })
        XCTAssertEqual(web.kind, "web")
        XCTAssertEqual(web.url, folder.appending(path: "first.html").standardizedFileURL.absoluteString)
        XCTAssertEqual(web.parent, caller)
        XCTAssertEqual(try listed(c).count, 2, "the page did not open beside the caller's pane, in its tab")

        let read = try page(c, .pageRead, ControlArgs(pane: .name("spec")), caller: caller)
        XCTAssertEqual(read.text, "First page")

        let moved = try page(c, .pageNavigate, ControlArgs(pane: .token(opened.pane), address: second.path))
        XCTAssertEqual(moved.title, "Second")
        XCTAssertEqual(
            try page(c, .pageNavigate, ControlArgs(pane: .token(opened.pane), navigation: .back)).title, "First")
        XCTAssertEqual(
            try page(c, .pageNavigate, ControlArgs(pane: .token(opened.pane), navigation: .forward)).title, "Second")
        XCTAssertNil(try page(c, .pageNavigate, ControlArgs(pane: .token(opened.pane), navigation: .reload)).error)

        _ = try send(c, .paneClose, ControlArgs(pane: .token(opened.pane))).get()
        XCTAssertNil(try listed(c).first { $0.kind == "web" }, "pane.close left the page open")
    }

    func test_anAddressThatNamesNothingIsRefusedWithTheReason() throws {
        let c = makeWindow()

        let reply = try send(c, .pageOpen, ControlArgs(address: "http://", newTab: true), caller: try shell(of: c))

        guard case .failure(let error) = reply else { return XCTFail("a hostless URL opened a page") }
        XCTAssertEqual(error.code, .badRequest)
        XCTAssertEqual(error.message, "A web address needs a host, such as localhost:3000.")
    }

    func test_aPageInATabOfItsOwnClosesWithTheAgentThatOpenedIt() throws {
        let c = makeWindow()
        let caller = try shell(of: c)
        _ = try split(caller, in: c)
        _ = try file("page.html", "<p>Page</p>")
        let opened = try page(c, .pageOpen, ControlArgs(address: "page.html", newTab: true), caller: caller)
        XCTAssertNotNil(try listed(c).first { $0.token == opened.pane })

        _ = try send(c, .paneClose, ControlArgs(pane: .token(caller))).get()

        waitUntil((try? listed(c).contains { $0.token == opened.pane }) == false, "the page to close with its parent")
    }

    func test_theHeadersAddressLoadsOnReturn_andItsBackControlGoesBack() throws {
        let c = makeWindow()
        let first = try file("first.html", "<title>First</title><p>First</p>")
        let second = try file("second.html", "<title>Second</title><p>Second</p>")
        let opened = try page(
            c, .pageOpen, ControlArgs(dir: .right, address: first.path), caller: try shell(of: c))
        let header = try pageHeader(of: c)

        let field = header.addressFieldForTesting.text
        XCTAssertTrue(c.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.string = second.path
        c.window.sendEvent(try TypedKey.returnKey.event(in: c.window))
        XCTAssertEqual(try page(c, .pageRead, ControlArgs(pane: .token(opened.pane))).title, "Second")

        let back = try XCTUnwrap(header.buttonForTesting(.back))
        waitUntil(back.isEnabled, "the back control to enable")
        try sendClick(to: back)
        XCTAssertEqual(try page(c, .pageRead, ControlArgs(pane: .token(opened.pane))).title, "First")
    }

    func test_closingAWebPaneThatIsItsTabsLastPaneIsRefusedOverItsTabsRunningFloat_andForceClosesIt() throws {
        let c = makeWindow()
        _ = try file("page.html", "<p>Page</p>")
        let opened = try page(c, .pageOpen, ControlArgs(address: "page.html", newTab: true), caller: try shell(of: c))
        try busyFloat(in: try pageTab(c, opened.pane), of: c)

        XCTAssertEqual(refusal(try send(c, .paneClose, ControlArgs(pane: .token(opened.pane))))?.code, .refused)

        _ = try send(c, .paneClose, ControlArgs(force: true, pane: .token(opened.pane))).get()
        XCTAssertFalse(try listed(c).contains { $0.token == opened.pane })
    }

    func test_closingAPaneCountsTheRunningFloatInItsWebChildsTab_andNotInAnotherPagesTab() throws {
        let c = makeWindow()
        let caller = try shell(of: c)
        _ = try split(caller, in: c, parent: caller)
        _ = try file("page.html", "<p>Page</p>")
        let stranger = try page(
            c, .pageOpen, ControlArgs(address: folder.appending(path: "page.html").path, newTab: true))
        try busyFloat(in: try pageTab(c, stranger.pane), of: c)
        XCTAssertNil(refusal(try send(c, .paneClose, ControlArgs(pane: .token(caller), dryRun: true))))

        let child = try page(c, .pageOpen, ControlArgs(address: "page.html", newTab: true), caller: caller)
        try busyFloat(in: try pageTab(c, child.pane), of: c)

        XCTAssertEqual(
            refusal(try send(c, .paneClose, ControlArgs(pane: .token(caller), dryRun: true)))?.code, .refused)
    }

    func test_aPageForAnotherPanesWorkspaceOpensItsTabThere() throws {
        let c = makeWindow()
        _ = try file("page.html", "<p>Page</p>")
        let other = c.openUnconfiguredWorkspace(at: folder)
        let target = try XCTUnwrap(c.firstPaneToken(of: try XCTUnwrap(c.openTab(in: other, cwd: folder, command: nil))))

        let opened = try page(
            c, .pageOpen, ControlArgs(pane: .token(target), address: "page.html", newTab: true),
            caller: try shell(of: c))

        XCTAssertEqual(c.workspaceID(of: try pageTab(c, opened.pane)), other)
    }

    func test_aPageCantSplitAFloat_andSaysSo() throws {
        let c = makeWindow()
        let caller = try shell(of: c)
        _ = try file("page.html", "<p>Page</p>")
        let float = try XCTUnwrap(
            c.openFloatPane(in: try tab(of: caller, in: c), running: PaneProgram(command: "claude"), cwd: nil))

        let reply = try send(
            c, .pageOpen, ControlArgs(pane: .token(float), dir: .right, address: "page.html"), caller: caller)

        XCTAssertEqual(
            refusal(reply)?.message, "Pane \(float) is a float, which a page can't split. Open it with --tab.")
    }

    func test_aNameATerminalAnswersToNeverReachesAnotherSessionsPage() throws {
        let c = makeWindow()
        let caller = try shell(of: c)
        let preview = try split(caller, in: c, parent: caller, name: "preview")
        let file = try file("page.html", "<p>Page</p>")
        let stranger = try page(c, .pageOpen, ControlArgs(name: "preview", address: file.path, newTab: true))

        XCTAssertEqual(refusal(try send(c, .pageRead, ControlArgs(pane: .name("preview"))))?.code, .notFound)
        _ = try send(c, .paneClose, ControlArgs(pane: .name("preview")), caller: caller).get()

        XCTAssertFalse(try listed(c).contains { $0.token == preview }, "the caller's terminal stayed open")
        XCTAssertTrue(try listed(c).contains { $0.token == stranger.pane }, "another session's page closed")
    }

    func test_closingAPaneCountsTheOtherWindowItsWebChildIsTheLastTabOf() throws {
        let a = makeWindow()
        let caller = try shell(of: a)
        _ = try split(caller, in: a)
        // swiftlint:disable:next window_controller_in_tests - a page whose parent is in another window
        let b = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: folder, pageFolders: nil)
        b.mountAndStart()
        others = [b]
        for c in [a, b] { c.appWindows = { [weak a, weak b] in [a, b].compactMap(\.self) } }
        let terminal = try XCTUnwrap(b.listing().workspaces.flatMap(\.tabs).flatMap(\.panes).first?.token)
        let terminalTab = try tab(of: terminal, in: b)
        _ = try file("page.html", "<p>Page</p>")
        _ = try page(
            a, .pageOpen, ControlArgs(pane: .token(terminal), address: "page.html", newTab: true), caller: caller)
        _ = try send(a, .tabClose, ControlArgs(tab: ControlAddress.tab(window: b.windowID, tab: terminalTab.raw))).get()

        XCTAssertEqual(
            refusal(try send(a, .paneClose, ControlArgs(pane: .token(caller), dryRun: true)))?.code, .refused)
    }
}
