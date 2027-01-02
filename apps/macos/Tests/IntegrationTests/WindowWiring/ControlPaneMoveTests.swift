import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import zen

@MainActor
final class ControlPaneMoveTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        c.workspacesCoordinator.openWorkspace(
            Workspace(title: "api", path: URL(fileURLWithPath: "/tmp"), tabs: [], env: [:]))
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func move(_ c: WindowController, _ args: ControlArgs) throws -> ControlReply {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .paneMove, args: args)
        ) { reply = $0 }
        return try XCTUnwrap(reply)
    }

    private func code(_ c: WindowController, _ args: ControlArgs) throws -> ControlErrorCode? {
        guard case .failure(let error) = try move(c, args) else { return nil }
        return error.code
    }

    private func address(_ tab: TabID, in c: WindowController) -> String {
        ControlAddress.tab(window: c.windowID, tab: tab.raw)
    }

    private func api(in c: WindowController) throws -> WorkspaceController {
        try XCTUnwrap(c.workspaces.first { $0.name == "api" })
    }

    private func home(in c: WindowController) throws -> WorkspaceController {
        try XCTUnwrap(c.workspaces.first { $0.name != "api" })
    }

    private func tiled(_ tab: TabController?) -> [Int] { tab?.tiledFrames.map(\.token) ?? [] }

    func test_aPaneMovedToAnotherTab_keepsItsSurfaceAndAttention_andTheUserStaysWhereTheyWere() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let from = try XCTUnwrap(source.activeID)
        c.handle(.command(.splitVertical))
        c.handle(.command(.newTab))
        let to = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.last)
        let surface = try XCTUnwrap(pane.surfaceID)
        let targetPane = try XCTUnwrap(tiled(c.controller(to)).first)

        let reply = try move(c, ControlArgs(pane: .token(pane.token), beside: .token(targetPane), side: .up))

        let layout = try XCTUnwrap(try reply.get() as? PaneLayoutResult)
        XCTAssertEqual(layout.tab, address(to, in: c))
        XCTAssertEqual(layout.panes.map(\.pane), [pane.token, targetPane])
        XCTAssertEqual(tiled(c.controller(from)).count, 1)
        let arrived = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(arrived.tab, to)
        XCTAssertTrue(arrived.pane.surface === pane.surface)
        XCTAssertEqual(arrived.pane.surfaceID, surface)
        XCTAssertEqual(c.attentionCoordinator.registeredTab(for: surface), to)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(spawned.count, 4)
        XCTAssertEqual(source.activeID, to)
        XCTAssertEqual(c.controller(to)?.focusedPaneToken, targetPane)
    }

    func test_theLastPaneOutClosesItsTab_andTheLastTabOutClosesItsWorkspace() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let target = try home(in: c)
        let first = try XCTUnwrap(source.activeID)
        c.handle(.command(.newTab))
        let second = try XCTUnwrap(source.activeID)
        let (a, b) = (
            try XCTUnwrap(tiled(c.controller(first)).first), try XCTUnwrap(tiled(c.controller(second)).first)
        )
        let landing = try XCTUnwrap(target.activeID)

        _ = try move(c, ControlArgs(tab: address(landing, in: c), pane: .token(b))).get()

        XCTAssertEqual(source.tabIDs, [first])
        XCTAssertEqual(c.workspaces.count, 2)
        XCTAssertNotNil(source.activeController?.view.superview)

        _ = try move(c, ControlArgs(workspace: target.name, pane: .token(a), newTab: true)).get()

        XCTAssertEqual(c.workspaces.map(\.id), [target.id])
        XCTAssertEqual(c.activeWorkspaceID, target.id)
        XCTAssertEqual(target.tabIDs.count, 2)
        XCTAssertEqual(c.pane(token: a)?.tab, target.tabIDs.last)
        XCTAssertEqual(c.pane(token: b)?.tab, landing)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_scratchsHeaderButtonMovesItsPaneToTheEndOfTheLayout() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.command(.splitVertical))
        let pane = try XCTUnwrap(tab.focusedPaneToken)
        let surface = try XCTUnwrap(c.pane(token: pane)?.pane.surface)
        c.handle(.command(.movePaneToScratch))

        try pressMoveToLayout(in: c)

        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertFalse(c.floats.isOpen)
        XCTAssertEqual(tiled(tab).last, pane)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertTrue(c.pane(token: pane)?.pane.surface === surface)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })

        let page = try XCTUnwrap(
            c.openPage(PageLaunch(address: "about:blank"), beside: pane, in: id, toward: .right, cwd: nil))
        _ = try move(c, ControlArgs(pane: .token(page), scratch: true)).get()
        c.handle(.toggleFloat(ToolFloat.scratch.id))

        try pressMoveToLayout(in: c)

        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertEqual(tiled(tab).last, page)
        XCTAssertEqual(tab.focusedPaneToken, page)
    }

    private func pressMoveToLayout(in c: WindowController) throws {
        var views = [try XCTUnwrap(c.window.contentView)]
        while let view = views.popLast() {
            if let button = view as? IconButton,
                button.accessibilityLabel() == PaneHeader.Control.moveToLayout.label
            {
                return button.onClick()
            }
            views += view.subviews
        }
        XCTFail("no header button moves a pane to the tab layout")
    }

    private func hidingScratchButton<Result>(_ body: () throws -> Result) rethrows -> Result {
        let state = AppConfig.State()
        state.general.hiddenToolbarButtons = [.scratch]
        return try AppConfig.$scopedState.withValue(state, operation: body)
    }

    func test_aPageInScratchKeepsItsSession_andZenReadsIt_butNotAnAgentsFloatPage() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let id = try XCTUnwrap(source.activeID)
        let tab = try XCTUnwrap(c.controller(id))
        let anchor = try XCTUnwrap(tab.focusedPaneToken)
        let record = PaneRecord(name: "spec", parent: anchor)
        let token = try XCTUnwrap(
            c.openPage(
                PageLaunch(address: "about:blank", record: record), beside: anchor, in: id, toward: .right, cwd: nil))
        let page = try XCTUnwrap(c.page(token: token)?.page.page)
        let login = tab.openFloatPage(PageLaunch(address: "", record: PaneRecord(parent: anchor)), cwd: nil)

        _ = try hidingScratchButton { try move(c, ControlArgs(pane: .token(token), scratch: true)).get() }

        let scratchButton = try XCTUnwrap(c.dock.floatButton(ToolFloat.scratch.id))
        XCTAssertFalse(scratchButton.isHidden, "the page in Scratch has no button in the toolbar")

        let held = try XCTUnwrap(c.page(token: token))
        XCTAssertEqual(held.page.location, .scratch)
        XCTAssertTrue(held.page.page === page)
        let inScratch = try XCTUnwrap(PagePlace(window: c, tab: id, pane: held.page))
        XCTAssertNil(PageResponder.floatRefusal(inScratch))
        let float = try XCTUnwrap(c.page(token: login))
        let signingIn = try XCTUnwrap(PagePlace(window: c, tab: id, pane: float.page))
        XCTAssertEqual(PageResponder.floatRefusal(signingIn)?.code, .refused)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(login), scratch: true)), .badRequest)

        hidingScratchButton { c.handle(.command(.newTab)) }
        XCTAssertTrue(scratchButton.isHidden, "another tab's page kept the button up")
        let other = try XCTUnwrap(source.activeID)
        _ = try move(c, ControlArgs(tab: address(other, in: c), pane: .token(token))).get()

        let arrived = try XCTUnwrap(c.page(token: token))
        XCTAssertEqual(arrived.tab, other)
        XCTAssertEqual(arrived.page.location, .tree)
        XCTAssertTrue(arrived.page.page === page)
        XCTAssertEqual(arrived.page.record, record)

        try assertAPageOpensInScratch(of: other, in: c, besidePane: token)
    }

    private func openInScratch(_ c: WindowController, _ pane: Int, named name: String, focus: Bool? = nil) {
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(
                id: 1, cmd: .pageOpen,
                args: ControlArgs(
                    focus: focus, pane: .token(pane), name: name, address: "about:blank", outliveParent: true,
                    scratch: true))
        ) { _ in }
    }

    private func listedBounds(_ c: WindowController, _ pane: Int) throws -> ListResult.Bounds? {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .view, args: ControlArgs(pane: .token(pane)))
        ) { reply = $0 }
        return try XCTUnwrap(try XCTUnwrap(reply).get() as? ViewResult).pane?.bounds
    }

    private func assertAPageOpensInScratch(of tab: TabID, in c: WindowController, besidePane pane: Int) throws {
        c.floats.toggle(.scratch)
        let shell = try XCTUnwrap(c.floats.scratch(in: tab))
        XCTAssertNotNil(try listedBounds(c, shell.token), "a showing Scratch shell has no bounds")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
        c.window.contentView?.addSubview(field)
        XCTAssertTrue(c.window.makeFirstResponder(field))
        let typing = try XCTUnwrap(c.window.firstResponder)
        openInScratch(c, pane, named: "first")
        XCTAssertTrue(c.window.firstResponder === typing, "a page opened without focus took the keyboard")

        let opened = try XCTUnwrap(c.floats.scratch(in: tab))
        let page = try XCTUnwrap(opened.page)
        XCTAssertEqual((shell.surface as? RecordingSurface)?.terminated, true)
        XCTAssertFalse(NavRegistry.shared.isLive(token: shell.token))
        XCTAssertTrue(c.floats.showsScratch(in: tab), "a showing Scratch hid when its page opened")
        XCTAssertNil(c.floats.shownSurface, "the ended shell still shows")

        XCTAssertNotNil(try listedBounds(c, opened.token), "a showing Scratch page has no bounds")

        c.floats.close()
        XCTAssertNil(try listedBounds(c, opened.token), "a hidden Scratch kept its bounds")
        page.viewport = CGSize(width: 390, height: 844)
        openInScratch(c, pane, named: "second")
        let reused = try XCTUnwrap(c.floats.scratch(in: tab))
        XCTAssertEqual(reused.token, opened.token)
        XCTAssertTrue(reused.page === page)
        XCTAssertEqual(reused.record, PaneRecord(name: "second", outlivesParent: true))
        XCTAssertNil(page.viewport)
        XCTAssertFalse(c.floats.isOpen, "a hidden Scratch showed without focus")

        openInScratch(c, pane, named: "third", focus: true)
        XCTAssertTrue(c.floats.showsScratch(in: tab))
        XCTAssertFalse(c.window.firstResponder === typing)
        field.removeFromSuperview()

        let holder = try XCTUnwrap(c.controller(tab))
        let agents = c.floats.openScratchPage(
            PageLaunch(address: "about:blank", agentID: "server/t6"), in: tab, of: holder, cwd: nil, size: .zero)
        XCTAssertNotEqual(agents, opened.token, "an agent's page loaded in the person's website store")
        XCTAssertFalse(NavRegistry.shared.isLive(token: opened.token))
        let next = try XCTUnwrap(c.floats.scratch(in: tab)?.page)
        XCTAssertTrue(
            (c.window.firstResponder as? NSView)?.isDescendant(of: next.view) == true,
            "Scratch held the keyboard, and the page that replaced it does not")

        c.removeTab(tab, by: .user)
        XCTAssertFalse(NavRegistry.shared.isLive(token: agents), "the page outlived its tab")
    }

    private func guideExample() throws -> [PaneCommands.Move] {
        let guide = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("cli/Sources/AgentSetup/Shared/Guides/move.md")
        let text = try String(contentsOf: guide, encoding: .utf8)
        let example = try XCTUnwrap(text.components(separatedBy: "### Worked example").last)
        let block = try XCTUnwrap(example.components(separatedBy: "```sh\n").dropFirst().first)
        return try XCTUnwrap(block.components(separatedBy: "```").first).split(separator: "\n").map { line in
            let words = line.prefix { $0 != "#" }.split(separator: " ").dropFirst().map(String.init)
            return try XCTUnwrap(try Zen.parseAsRoot(words) as? PaneCommands.Move)
        }
    }

    func test_theMoveGuidesWorkedExampleLandsInTheLayoutItDraws() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(try api(in: c).activeController)
        c.handle(.command(.splitVertical))
        c.handle(.command(.splitVertical))
        c.handle(.command(.splitHorizontal))
        let tokens = Dictionary(uniqueKeysWithValues: zip(["a", "b", "c", "d"], tiled(tab)))
        func token(_ address: ControlAddress.Pane?) throws -> ControlAddress.Pane? {
            guard case .name(let name)? = address else { return address }
            return .token(try XCTUnwrap(tokens[name]))
        }

        let focused = tab.focusedPaneToken

        for command in try guideExample() {
            var args = command.args
            args.pane = try token(args.pane)
            args.beside = try token(args.beside)
            _ = try move(c, args).get()
        }

        XCTAssertEqual(tab.focusedPaneToken, focused)
        let frames = Dictionary(uniqueKeysWithValues: tab.tiledFrames.map { ($0.token, $0.frame) })
        let a = try XCTUnwrap(frames[try XCTUnwrap(tokens["a"])])
        let b = try XCTUnwrap(frames[try XCTUnwrap(tokens["b"])])
        let below = try XCTUnwrap(frames[try XCTUnwrap(tokens["c"])])
        let d = try XCTUnwrap(frames[try XCTUnwrap(tokens["d"])])
        XCTAssertEqual(a.minX, d.minX)
        XCTAssertNotEqual(a.minY, d.minY)
        XCTAssertGreaterThan(b.minX, a.maxX)
        XCTAssertEqual(b.height, a.union(d).height, accuracy: 1)
        XCTAssertEqual(below.width, a.union(b).width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(abs(below.midY - a.union(d).midY), a.union(d).height / 2)
    }
}
