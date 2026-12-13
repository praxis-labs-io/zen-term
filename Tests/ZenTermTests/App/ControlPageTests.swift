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

    private func send(_ cmd: ControlCommand, _ args: ControlArgs, relayedFrom terminal: String? = nil) throws
        -> ControlReply
    {
        var responder = responder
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
        let admitted = try routing.admitted(
            ControlRequest(
                id: 2, cmd: .pageRead, args: ControlArgs(workspace: "/unused", pane: .name("relayed")),
                caller: ControlCaller(pane: nil, cwd: nil, terminal: "work-dev/t5"))
        ).get()
        XCTAssertEqual(admitted.args.pane, .token(opened.pane))
        XCTAssertNil(admitted.args.workspace)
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
