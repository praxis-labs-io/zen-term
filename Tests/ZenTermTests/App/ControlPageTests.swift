import AppKit
import ControlProtocol
import LayoutKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class ControlPageTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var folder: URL!
    private let originalPresence = WindowController.isPresent

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        GeneralConfig.setCurrentForTesting(.builtIn)
        folder = FileManager.default.temporaryDirectory.appending(path: "ControlPageTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        try? FileManager.default.removeItem(at: folder)
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow(on machine: String? = nil) -> WindowController {
        // swiftlint:disable:next window_controller_in_tests - the wiring tests for the page commands' args reaching a page
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory, pageFolders: nil)
        if let machine {
            let tab = LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(.init(cwd: folder.path)), drawers: .init(), floats: [])
            let workspace = LayoutDocument.Workspace(
                key: UUID(), folder: folder.path, configured: false, name: nil, pinnedName: nil, worktree: nil,
                tabs: [tab])
            c.restore(
                [.init(layout: workspace, machineID: machine, config: nil, origin: nil, view: nil, focusedPanes: [:])],
                active: 0)
        }
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(c)
        return c
    }

    private var pageWaits = PageResponder.Waits()

    private var responder: ControlResponder {
        var responder = ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
        responder.pageWaits = pageWaits
        return responder
    }

    private func send(
        _ cmd: ControlCommand, _ args: ControlArgs, relayedFrom terminal: String? = nil,
        bringForward: @escaping (WindowController) -> Void = { _ in }
    ) throws -> ControlReply {
        var responder = responder
        responder.bringForward = bringForward
        responder.terminalAddress = { $0 is RecordingSurface ? "work-dev/t5" : nil }
        let caller = terminal.map { ControlCaller(pane: nil, cwd: nil, terminal: $0) }
        var reply: ControlReply?
        responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args, caller: caller)) { reply = $0 }
        waitUntil(reply != nil, "\(cmd.rawValue) to answer", timeout: 10)
        return try XCTUnwrap(reply)
    }

    private func page(_ html: String) throws -> Int {
        let file = folder.appending(path: "index.html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        let opened = try XCTUnwrap(
            try send(.pageOpen, ControlArgs(address: file.path, newTab: true)).get() as? PageResult)
        XCTAssertNil(opened.error)
        return opened.pane
    }

    // A closed loopback port: the pane opens and answers whether or not its page loads.
    func test_aRelayedCallerOpensAPageBesideItsPane_andReachesOnlyThePagesItOpened() throws {
        _ = makeWindow(on: "work-dev")
        pageWaits.settle = 2
        let closed = "http://127.0.0.1:9/"
        let others = try XCTUnwrap(try send(.pageOpen, ControlArgs(address: closed, newTab: true)).get() as? PageResult)

        let opened = try XCTUnwrap(
            try send(.pageOpen, ControlArgs(dir: .right, name: "relayed", address: closed), relayedFrom: "work-dev/t5")
                .get() as? PageResult)
        var routing = responder
        routing.terminalAddress = { $0 is RecordingSurface ? "work-dev/t5" : nil }
        for cmd in [ControlCommand.pageRead, .pageWait] {
            let admitted = try routing.admitted(
                ControlRequest(
                    id: 2, cmd: cmd, args: ControlArgs(workspace: "/unused", pane: .name("relayed")),
                    caller: ControlCaller(pane: nil, cwd: nil, terminal: "work-dev/t5"))
            ).get()
            XCTAssertEqual(admitted.args.pane, .token(opened.pane))
            XCTAssertNil(admitted.args.workspace)
        }
        let read = try XCTUnwrap(
            try send(.pageRead, ControlArgs(pane: .token(opened.pane)), relayedFrom: "work-dev/t5").get()
                as? PageResult)
        XCTAssertEqual(read.pane, opened.pane)

        let code = { (reply: ControlReply) -> ControlErrorCode? in
            if case .failure(let error) = reply { return error.code }
            return nil
        }
        XCTAssertEqual(
            code(try send(.pageRead, ControlArgs(pane: .token(others.pane)), relayedFrom: "work-dev/t5")), .notFound)
        XCTAssertEqual(code(try send(.view, ControlArgs(), relayedFrom: "work-dev/t5")), .refused)
        XCTAssertEqual(
            code(try send(.pageRead, ControlArgs(pane: .token(opened.pane)), relayedFrom: "work-dev/t9")), .notShown)
    }

    func test_aRelayedCallerCannotOpenAPageInAnotherMachinesWorkspace() throws {
        _ = makeWindow()
        let response = try send(.pageOpen, ControlArgs(address: "localhost:3000"), relayedFrom: "work-dev/t5")
        guard case .failure(let error) = response else { return XCTFail("The page opened in this Mac's workspace") }
        XCTAssertEqual(error.code, .refused)
    }

    func test_aFloatPageShowsOverItsTab_refusesReadsEvalAndSnapshot_andAWaitAnswersItsURL() throws {
        let window = makeWindow()
        let login = folder.appending(path: "login.html")
        let done = folder.appending(path: "done.html")
        try "<p>Sign in</p>".write(to: login, atomically: true, encoding: .utf8)
        try "<p>Done</p>".write(to: done, atomically: true, encoding: .utf8)

        guard
            case .failure(let sized) = try send(
                .pageOpen, ControlArgs(dir: .right, address: login.path, width: .points(440), float: true))
        else { return XCTFail("a sized float opened") }
        XCTAssertEqual(sized.code, .badRequest)

        let opened = try XCTUnwrap(
            try send(.pageOpen, ControlArgs(address: login.path, float: true)).get() as? PageResult)
        let shown = try XCTUnwrap(window.page(token: opened.pane))
        XCTAssertTrue(shown.page.isFloat)
        XCTAssertNotNil(shown.page.page.view.window, "a float shows at once")
        let view = try XCTUnwrap(try send(.view, ControlArgs()).get() as? ViewResult)
        let listed = view.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } }
        XCTAssertEqual(listed.first { $0.token == opened.pane }?.float, true)

        let pane = ControlAddress.Pane.token(opened.pane)
        for (cmd, args) in [
            (ControlCommand.pageRead, ControlArgs(pane: pane)),
            (.pageEval, ControlArgs(pane: pane, script: "return 1")),
            (.pageNavigate, ControlArgs(pane: pane, address: done.path, waitFor: "Done")),
            (.paneSnapshot, ControlArgs(pane: pane)),
        ] {
            guard case .failure(let error) = try send(cmd, args) else { return XCTFail("\(cmd.rawValue) answered") }
            XCTAssertEqual(error.code, .refused, cmd.rawValue)
            XCTAssertTrue(error.message.contains("a float a person acts on"), error.message)
        }

        let under = try XCTUnwrap(listed.first { $0.kind != "web" }?.token)
        guard case .failure(let error) = try send(.paneSnapshot, ControlArgs(pane: .token(under))) else {
            return XCTFail("a snapshot of a pane under the float answered")
        }
        XCTAssertTrue(error.message.contains("under a web float"), error.message)

        _ = try send(.pageNavigate, ControlArgs(pane: pane, address: done.path)).get()
        let waited = try XCTUnwrap(
            try send(.pageWait, ControlArgs(pane: pane, url: "done.html", timeout: 5)).get() as? WaitResult)
        XCTAssertEqual(waited.reason, .url)
        XCTAssertEqual(waited.url, done.absoluteString)

        _ = try send(.paneClose, ControlArgs(pane: pane)).get()
        XCTAssertNil(window.page(token: opened.pane))
        let after = try XCTUnwrap(try send(.view, ControlArgs()).get() as? ViewResult)
        XCTAssertEqual(
            after.windows.flatMap { $0.workspaces.flatMap(\.tabs) }.count, 1, "closing a float leaves its tab")
    }

    func test_openingAFloatRaisesItsWindow_andClosePaneClosesTheFloat() throws {
        let window = makeWindow()
        let file = folder.appending(path: "login.html")
        try "<p>Sign in</p>".write(to: file, atomically: true, encoding: .utf8)
        var raised = false
        let response = try send(.pageOpen, ControlArgs(address: file.path, float: true)) { raised = $0 === window }
        let opened = try XCTUnwrap(try response.get() as? PageResult)
        XCTAssertTrue(raised)
        let shown = try XCTUnwrap(window.page(token: opened.pane))

        window.handle(.newTab)
        window.selectTab(shown.tab)
        let firstResponder = try XCTUnwrap(window.window.firstResponder as? NSView)
        XCTAssertTrue(firstResponder.isDescendant(of: shown.page.page.view))

        let keys = KeyInterceptor()
        keys.setKeymap([Chord(command: true, key: "w"): .closePane])
        keys.onReservedChord = { window.handle($0) }
        keys.start()
        defer { keys.stop() }
        NSApp.sendEvent(try TypedKey.chord("w", .command, keyCode: 13).event(in: window.window))

        XCTAssertNil(window.page(token: opened.pane))
        XCTAssertEqual(window.tabOrderForTesting.count, 2)
    }

    func test_aReadThatAsksForLinksAnswersThePagesLinks() throws {
        _ = makeWindow()
        let token = try page(#"<p>Hi</p><a href="https://example.com/docs">Docs</a>"#)

        let read = try XCTUnwrap(
            try send(.pageRead, ControlArgs(pane: .token(token), links: true)).get() as? PageResult)
        XCTAssertEqual(read.links, [PageResult.Link(text: "Docs", url: "https://example.com/docs")])

        let plain = try XCTUnwrap(try send(.pageRead, ControlArgs(pane: .token(token))).get() as? PageResult)
        XCTAssertNil(plain.links)
    }

    func test_aLoadWaitingForTextThatNeverShowsAnswersAnErrorWithItsPane() throws {
        _ = makeWindow()
        let token = try page("<p>Loading</p>")
        pageWaits.text = 0

        let answer = try XCTUnwrap(
            try send(.pageNavigate, ControlArgs(pane: .token(token), navigation: .reload, waitFor: "Ready")).get()
                as? PageResult)
        XCTAssertEqual(answer.pane, token)
        XCTAssertEqual(answer.error, "The page did not show \"Ready\" within 0 seconds.")
    }

    func test_anEvalAnswersTheScriptsValue() throws {
        _ = makeWindow()
        let token = try page("<p>Hi</p>")

        let answer = try XCTUnwrap(
            try send(.pageEval, ControlArgs(pane: .token(token), script: "return 1 + 1")).get() as? PageEvalResult)
        XCTAssertEqual(answer, PageEvalResult(pane: token, value: .number(2)))

        let window = try XCTUnwrap(controllers.first)
        let handle = try XCTUnwrap(window.pages().first { $0.page.token == token }?.page)
        handle.page.load(folder.appending(path: "missing.html"))
        guard
            case .failure(let error) = try send(
                .pageEval, ControlArgs(pane: .token(token), script: "return 7"))
        else { return XCTFail("eval answered after the page failed to load") }
        XCTAssertEqual(error.code, .refused)
        XCTAssertEqual(error.message, handle.page.failure)
    }

    func test_downloadConfirmationAnswersThroughTheWindow() throws {
        let window = makeWindow()
        let token = try page("<p>Download</p>")
        let page = try XCTUnwrap(window.pages().first { $0.page.token == token }?.page.page)
        let delegate = try XCTUnwrap(page.delegate)
        var approved: Bool?

        delegate.page(page, confirmDownload: "report.pdf", from: "example.com") { approved = $0 }

        XCTAssertTrue(window.isConfirmOpen)
        XCTAssertTrue(confirmTexts(in: window).contains("Save report.pdf from example.com to Downloads?"))
        try sendKeys([.tab, .tab, .returnKey], to: window)

        XCTAssertEqual(approved, true)
        XCTAssertFalse(window.isConfirmOpen)
    }

    func test_aConsoleReadAnswersWhatThePageLogged() throws {
        _ = makeWindow()
        let token = try page("<script>console.error('broke')</script>")
        let answer = try XCTUnwrap(try send(.pageConsole, ControlArgs(pane: .token(token))).get() as? PageConsoleResult)
        XCTAssertEqual(answer.entries, [PageConsoleResult.Entry(seq: 1, kind: .error, text: "broke")])
        let later = try XCTUnwrap(
            try send(.pageConsole, ControlArgs(pane: .token(token), after: 1)).get() as? PageConsoleResult)
        XCTAssertEqual(later.entries, [])
    }
}
