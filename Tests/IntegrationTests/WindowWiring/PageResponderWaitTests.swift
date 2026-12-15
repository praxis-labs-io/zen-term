import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PageResponderWaitTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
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
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(c)
        return c
    }

    private var responder: ControlResponder {
        ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
    }

    func test_parentWaitOnWebPaneResolvesWithMessageValue_andNonParentIsRefused() async throws {
        let c = makeWindow()
        let parentToken = try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
        let tab = try XCTUnwrap(c.pane(token: parentToken)?.tab)
        guard
            case .opened(let otherToken)? = c.splitPane(parentToken, in: tab, axis: .horizontal, command: nil, cwd: nil)
        else { return XCTFail("failed to split") }

        let pageToken = try XCTUnwrap(
            c.openPage(
                PageLaunch(
                    address: "http://127.0.0.1:4555/tok/index.html",
                    record: PaneRecord(name: "opt", parent: parentToken)),
                beside: parentToken, in: tab, toward: .right, cwd: nil))
        let page = try XCTUnwrap(c.page(token: pageToken)?.page.page)
        defer { page.end() }

        var nonParentReply: ControlReply?
        responder.respond(
            to: ControlRequest(
                id: 1, cmd: .pageWait, args: ControlArgs(pane: .token(pageToken), timeout: 10),
                caller: ControlCaller(pane: otherToken))
        ) { nonParentReply = $0 }
        guard case .failure(let refusal) = try XCTUnwrap(nonParentReply) else {
            return XCTFail("expected non-parent refusal")
        }
        XCTAssertEqual(refusal.code, .refused)

        var waitReply: ControlReply?
        let done = expectation(description: "page.wait answered")
        responder.respond(
            to: ControlRequest(
                id: 2, cmd: .pageWait, args: ControlArgs(pane: .token(pageToken), timeout: 10),
                caller: ControlCaller(pane: parentToken))
        ) {
            waitReply = $0
            done.fulfill()
        }

        await Task.yield()
        XCTAssertTrue(page.messages.deliver(.object(["choice": .string("a")])))
        await fulfillment(of: [done], timeout: 2)

        guard case .success(let payload) = try XCTUnwrap(waitReply), let result = payload as? WaitResult else {
            return XCTFail("expected WaitResult")
        }
        XCTAssertEqual(result.reason, .message)
        XCTAssertEqual(result.value, .object(["choice": .string("a")]))
        XCTAssertEqual(result.pane?.token, pageToken)
    }

    func test_closingWebPaneWhileParentWaitsAnswersClosed() throws {
        let c = makeWindow()
        let parentToken = try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
        let tab = try XCTUnwrap(c.pane(token: parentToken)?.tab)

        let pageToken = try XCTUnwrap(
            c.openPage(
                PageLaunch(
                    address: "http://127.0.0.1:4555/tok/index.html",
                    record: PaneRecord(name: "opt", parent: parentToken)),
                beside: parentToken, in: tab, toward: .right, cwd: nil))

        var waitReply: ControlReply?
        let done = expectation(description: "page.wait closed")
        responder.respond(
            to: ControlRequest(
                id: 1, cmd: .pageWait, args: ControlArgs(pane: .token(pageToken), timeout: 10),
                caller: ControlCaller(pane: parentToken))
        ) {
            waitReply = $0
            done.fulfill()
        }

        c.removePane(pageToken, in: tab, by: .agent)
        wait(for: [done], timeout: 2)

        guard case .success(let payload) = try XCTUnwrap(waitReply), let result = payload as? WaitResult else {
            return XCTFail("expected WaitResult")
        }
        XCTAssertEqual(result.reason, .closed)
    }

    func test_unwaitedMessageForwardsNilErrorThroughTabCanvasAndFloatWithoutTreatingSuccessAsMissingParent()
        async throws
    {
        let c = makeWindow()
        let parentToken = try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
        let tab = try XCTUnwrap(c.pane(token: parentToken)?.tab)
        let tabController = try XCTUnwrap(c.controller(tab))

        let splitPageToken = try XCTUnwrap(
            c.openPage(
                PageLaunch(
                    address: "http://127.0.0.1:4555/tok/index.html",
                    record: PaneRecord(name: "split-opt", parent: parentToken)),
                beside: parentToken, in: tab, toward: .right, cwd: nil))
        let splitPage = try XCTUnwrap(c.page(token: splitPageToken)?.page.page)
        defer { splitPage.end() }

        let floatPageToken = tabController.openFloatPage(
            PageLaunch(
                address: "http://127.0.0.1:4555/tok/float.html",
                record: PaneRecord(name: "float-opt", parent: parentToken)),
            cwd: nil)
        let floatPage = try XCTUnwrap(c.page(token: floatPageToken)?.page.page)
        defer { floatPage.end() }

        let splitDelegate = try XCTUnwrap(splitPage.delegate)
        let floatDelegate = try XCTUnwrap(floatPage.delegate)
        let shellReply = await splitDelegate.page(splitPage, didSendMessage: #"{"choice":"left"}"#)
        XCTAssertEqual(shellReply, "The parent pane is at a shell, not running an agent.")
        let floatShellReply = await floatDelegate.page(floatPage, didSendMessage: #"{"choice":"left"}"#)
        XCTAssertEqual(floatShellReply, "The parent pane is at a shell, not running an agent.")

        let originalHandler = tabController.onPageMessage
        defer { tabController.onPageMessage = originalHandler }
        tabController.onPageMessage = { _, _ in nil }

        let splitAccepted = await splitDelegate.page(splitPage, didSendMessage: #"{"choice":"left"}"#)
        XCTAssertNil(splitAccepted)
        let floatAccepted = await floatDelegate.page(floatPage, didSendMessage: #"{"choice":"left"}"#)
        XCTAssertNil(floatAccepted)
        let tabAccepted = await tabController.page(splitPage, didSendMessage: #"{"choice":"left"}"#)
        XCTAssertNil(tabAccepted)
    }
}
