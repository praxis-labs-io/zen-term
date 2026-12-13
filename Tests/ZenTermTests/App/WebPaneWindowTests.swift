import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class WebPaneWindowTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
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
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        try? FileManager.default.removeItem(at: folder)
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        // swiftlint:disable:next window_controller_in_tests - the wiring of the page commands and the page header
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: folder)
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controller = c
        return c
    }

    private func send(
        _ c: WindowController, _ cmd: ControlCommand, _ args: ControlArgs, caller: Int? = nil
    ) throws -> ControlReply {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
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

        let field = header.addressFieldForTesting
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
}
