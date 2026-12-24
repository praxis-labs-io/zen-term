import AppKit
import ControlProtocol
import PageKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ControlPageNavigationTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        folder = FileManager.default.temporaryDirectory.appending(path: "page-navigation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["one", "two", "three"] {
            try "<a id=\"next\" href=\"three.html\">\(name)</a>".write(
                to: folder.appending(path: "\(name).html"), atomically: true, encoding: .utf8)
        }
    }

    override func tearDownWithError() throws {
        if let controller {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private func send(_ cmd: ControlCommand, _ args: ControlArgs) async -> ControlReply {
        let responder = ControlResponder(
            windows: { [unowned self] in [controller].compactMap { $0 } }, keyWindow: { [unowned self] in controller })
        return await withCheckedContinuation { answer in
            responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args)) { answer.resume(returning: $0) }
        }
    }

    private func file(_ name: String) -> URL { folder.appending(path: "\(name).html") }

    func test_eachAgentNavigationIsRecordedForTheOtherMacs_andAFollowedLinkIsNot() async throws {
        let window = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: folder,
            pageFolders: nil)
        window.mountAndStart()
        controller = window
        let shell = try XCTUnwrap(window.activeController?.paneHandles.first?.token)
        let token = try XCTUnwrap(
            window.activeController?.openPage(
                PageLaunch(address: file("one").path), beside: shell, toward: .right, cwd: folder))
        let page = try XCTUnwrap(window.page(token: token)?.1.page)
        _ = await page.settled(within: 5)
        XCTAssertNil(page.agentNavigation)

        let navigated = await send(.pageNavigate, ControlArgs(pane: .token(token), address: file("two").path))
        XCTAssertTrue(navigated.isSuccess)
        let second = try XCTUnwrap(page.agentNavigation)
        XCTAssertEqual(second.url.lastPathComponent, "two.html")

        _ = try await page.evaluate("document.getElementById('next').click()", within: 5)
        await waitUntil("the link to load") { page.url?.lastPathComponent == "three.html" && !page.isLoading }
        XCTAssertEqual(page.agentNavigation, second, "a link moved the page on the other Macs")

        let back = await send(.pageNavigate, ControlArgs(pane: .token(token), navigation: .back))
        XCTAssertTrue(back.isSuccess)
        XCTAssertNotEqual(page.agentNavigation, second)
        XCTAssertEqual(page.agentNavigation?.url.lastPathComponent, "two.html")

        let listed = { window.listing().workspaces.flatMap(\.tabs).flatMap(\.panes).first { $0.token == token } }
        XCTAssertEqual(listed()?.file, file("two").path)
        page.load(try XCTUnwrap(URL(string: "about:blank")))
        _ = await page.settled(within: 5)
        XCTAssertEqual(listed()?.url, "about:blank")
        XCTAssertNil(listed()?.file)
    }
}
