import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class PaneFamilyTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var raised: [WindowController] = []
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

    @discardableResult
    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.appWindows = { [weak self] in self?.controllers ?? [] }
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(c)
        return c
    }

    private var responder: ControlResponder {
        var responder = ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
        responder.bringForward = { [unowned self] in raised.append($0) }
        return responder
    }

    private func send(_ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), from pane: Int? = nil)
        -> () -> ControlReply?
    {
        var reply: ControlReply?
        responder.respond(
            to: ControlRequest(id: 1, cmd: cmd, args: args, caller: pane.map(ControlCaller.init(pane:)))
        ) { reply = $0 }
        return { reply }
    }

    private func answer(_ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), from pane: Int? = nil) throws
        -> ControlReply
    {
        try XCTUnwrap(send(cmd, args, from: pane)(), "\(cmd.rawValue) did not answer at once")
    }

    private func folder(_ name: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zen-run-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func startFolder(of token: Int) throws -> String? { try surface(token).lastConfig?.workingDirectory?.path }

    private enum Placement { case float, tab, split }

    // Opens a pane as zen's adopted run lands: beside `target`, or its parent, with the record its labels carry.
    private func start(
        _ command: String, from parent: Int, _ placement: Placement, beside target: Int? = nil, name: String? = nil,
        outlives: Bool = false, focus: Bool = false
    ) throws -> Int {
        let anchor = target ?? parent
        let found = try XCTUnwrap(responder.locate(pane: anchor))
        let program = PaneProgram(command: command)
        let token: Int
        switch placement {
        case .float:
            token = try XCTUnwrap(found.window.openFloatPane(in: found.tab, running: program, cwd: nil))
        case .tab:
            let workspace = try XCTUnwrap(found.window.workspaceID(of: found.tab))
            let tab = try XCTUnwrap(found.window.openTab(in: workspace, cwd: nil, command: program))
            token = try XCTUnwrap(found.window.firstPaneToken(of: tab))
        case .split:
            let result = found.window.splitPane(anchor, in: found.tab, axis: .vertical, command: program, cwd: nil)
            guard case .opened(let opened)? = result else {
                return try XCTUnwrap(nil, "no split: \(String(describing: result))")
            }
            token = opened
            if focus, let new = found.window.pane(token: opened) { found.window.focus(new.pane.surfaceID, in: new.tab) }
        }
        found.window.updateRecord(pane: token) {
            $0.parent = parent
            $0.name = name
            $0.outlivesParent = outlives
        }
        return token
    }

    private func openTab(at folder: URL, in window: WindowController) throws -> Int {
        let tab = try XCTUnwrap(window.openTab(in: window.activeWorkspaceID, cwd: folder, command: nil))
        return try XCTUnwrap(window.firstPaneToken(of: tab))
    }

    private func resolve(_ address: ControlAddress.Pane, from pane: Int?) -> Result<Int, ControlError> {
        let request = ControlRequest(
            id: 1, cmd: .paneFocus, args: ControlArgs(pane: address), caller: pane.map(ControlCaller.init(pane:)))
        return responder.pane(address, for: request).map(\.pane.token)
    }

    private func error(_ reply: ControlReply) -> ControlError? {
        guard case .failure(let error) = reply else { return nil }
        return error
    }

    private func token(of surface: RecordingSurface) throws -> Int {
        try XCTUnwrap(surface.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func surface(_ token: Int) throws -> RecordingSurface {
        try XCTUnwrap(spawned.first { (try? self.token(of: $0)) == token })
    }

    private func everyPane(_ c: WindowController) -> [ListResult.Pane] {
        c.listing().workspaces.flatMap(\.tabs).flatMap(\.panes)
    }

    private func listed(_ token: Int, in c: WindowController) throws -> ListResult.Pane {
        try XCTUnwrap(everyPane(c).first { $0.token == token })
    }

    private func script(of surface: RecordingSurface) -> String { surface.lastConfig?.args.last ?? "" }

    private func report(_ state: TerminalProgramStatus.State, from surface: RecordingSurface) {
        surface.delegate?.surface(surface, programStatusDidChange: TerminalProgramStatus(state: state, app: "claude"))
    }

    private func isOpen(_ token: Int, in c: WindowController) -> Bool { everyPane(c).contains { $0.token == token } }

    private func family(in c: WindowController, outliving: Bool = false) throws
        -> (lead: Int, parent: Int, child: Int, grandchild: Int)
    {
        let lead = try token(of: XCTUnwrap(spawned.first))
        let parent = try start("claude", from: lead, .split, focus: true)
        let child = try start("claude", from: parent, .tab, name: "review", outlives: outliving)
        let grandchild = try start("claude", from: child, .tab, name: "tests")
        return (lead, parent, child, grandchild)
    }

    private func pressClose(_ c: WindowController) throws {
        let content = try XCTUnwrap(c.window.contentView)
        let button = try XCTUnwrap(
            Self.descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == "Close" })
        button.performClick(nil)
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    func test_closingAPaneClosesItsChildrenAndTheirsWhereverTheyAre() throws {
        let c = makeWindow()
        let family = try family(in: c)
        XCTAssertEqual(c.listing().workspaces.flatMap(\.tabs).count, 3)

        _ = try answer(.paneClose, ControlArgs(pane: .token(family.parent)))

        waitUntil(!isOpen(family.grandchild, in: c), "the grandchild closing")
        XCTAssertFalse(isOpen(family.child, in: c))
        XCTAssertTrue(isOpen(family.lead, in: c))
        XCTAssertEqual(c.listing().workspaces.flatMap(\.tabs).count, 1)
    }

    func test_aPaneWithARunningChildIsRefusedNamingIt_andForceClosesBoth() throws {
        let c = makeWindow()
        let family = try family(in: c)
        try surface(family.grandchild).isBusy = true
        try surface(family.grandchild).title = "swift test --parallel"

        let refusal = try XCTUnwrap(error(try answer(.paneClose, ControlArgs(pane: .token(family.parent)))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.message, "Closing pane \(family.parent) would stop tests.")
        XCTAssertEqual(refusal.details?.panes.map(\.token), [family.grandchild])
        XCTAssertEqual(refusal.details?.panes.map(\.name), ["tests"])
        XCTAssertTrue(isOpen(family.parent, in: c))

        _ = try answer(.paneClose, ControlArgs(force: true, pane: .token(family.parent)))
        waitUntil(!isOpen(family.grandchild, in: c), "the grandchild closing")
    }

    func test_aParentClosesItsRunningHelperAndThatHelpersChildrenWithoutForce() throws {
        let c = makeWindow()
        let family = try family(in: c)
        try surface(family.child).isBusy = true
        try surface(family.grandchild).isBusy = true

        let refused = try XCTUnwrap(
            error(try answer(.paneClose, ControlArgs(pane: .token(family.child)), from: family.lead)),
            "a pane that is not the helper's parent closes its running work")
        XCTAssertEqual(refused.details?.panes.map(\.token), [family.child, family.grandchild])
        XCTAssertTrue(isOpen(family.child, in: c))

        XCTAssertTrue(try answer(.paneClose, ControlArgs(pane: .token(family.child)), from: family.parent).isSuccess)
        waitUntil(!isOpen(family.grandchild, in: c), "the helper's child closing with it")
        XCTAssertFalse(isOpen(family.child, in: c))
        XCTAssertTrue(isOpen(family.parent, in: c))
    }

    func test_aParentClosesARunningHelperSplitBesideIt() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let helper = try start("claude", from: lead, .split)
        try surface(helper).isBusy = true

        XCTAssertTrue(try answer(.paneClose, ControlArgs(pane: .token(helper)), from: lead).isSuccess)
        XCTAssertFalse(isOpen(helper, in: c))
    }

    func test_aParentClosingItsHelperIsStillRefusedOverRunningWorkItDidNotStart() throws {
        let c = makeWindow()
        let family = try family(in: c)
        try surface(family.child).isBusy = true
        let childTab = try XCTUnwrap(c.pane(token: family.child)?.tab)
        try XCTUnwrap(c.controllerForTesting(tab: childTab)).toggleBottomDrawer()
        let drawer = try XCTUnwrap(spawned.last)
        drawer.isBusy = true

        let refusal = try XCTUnwrap(
            error(try answer(.paneClose, ControlArgs(pane: .token(family.child)), from: family.parent)))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.panes.map(\.token), [try token(of: drawer)])
        XCTAssertTrue(isOpen(family.child, in: c))
    }

    func test_theCloseWarningNamesARunningChild_andConfirmingClosesIt() throws {
        let c = makeWindow()
        let family = try family(in: c)
        try surface(family.child).isBusy = true
        try surface(family.child).title = "Reviewing x.swift"
        XCTAssertTrue(c.focusedSurfaceForTesting === (try surface(family.parent)))

        c.handle(.closePane)

        XCTAssertTrue(c.isConfirmOpen, "a running child closes without asking")
        XCTAssertTrue(
            confirmTexts(in: c).contains("Closing this pane will stop the process running in it, including review."),
            "\(confirmTexts(in: c))")
        XCTAssertTrue(isOpen(family.child, in: c))

        try pressClose(c)
        waitUntil(!isOpen(family.grandchild, in: c), "the grandchild closing")
        XCTAssertFalse(isOpen(family.parent, in: c))
        XCTAssertFalse(isOpen(family.child, in: c))
    }

    func test_closingATabOrAWorkspaceClosesTheChildrenStartedInIt() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let helper = try start("claude", from: lead, .tab)
        let child = try start("claude", from: helper, .float)
        let helperTab = try XCTUnwrap(c.pane(token: helper)?.tab)

        _ = try answer(.tabClose, ControlArgs(tab: ControlAddress.tab(window: c.windowID, tab: helperTab.raw)))
        waitUntil(!isOpen(child, in: c), "the child closing with its parent's tab")

        let other = c.openUnconfiguredWorkspace(at: FileManager.default.temporaryDirectory, named: "other")
        let otherPane = try XCTUnwrap(c.listing(of: other)?.tabs.first?.panes.first?.token)
        let placedHere = try start("claude", from: otherPane, .tab, beside: lead)
        XCTAssertEqual(
            c.pane(token: placedHere).flatMap { c.workspaceID(of: $0.tab) },
            c.pane(token: lead).flatMap { c.workspaceID(of: $0.tab) })

        _ = try answer(.workspaceClose, ControlArgs(workspace: "other"))
        waitUntil(!isOpen(placedHere, in: c), "a child in another workspace closing with its parent's")
        XCTAssertTrue(isOpen(lead, in: c))
    }

    private func childInAnotherWindow() throws -> (a: WindowController, b: WindowController, parent: Int, child: Int) {
        let a = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let b = makeWindow()
        let elsewhere = try token(of: XCTUnwrap(spawned.last))
        let parent = try start("claude", from: lead, .split)
        let child = try start("claude", from: parent, .tab, beside: elsewhere, name: "review")
        XCTAssertTrue(isOpen(child, in: b), "the child opened beside the pane it was given")
        return (a, b, parent, child)
    }

    func test_closingAParentClosesItsChildInAnotherWindow() throws {
        let family = try childInAnotherWindow()

        XCTAssertTrue(try answer(.paneClose, ControlArgs(pane: .token(family.parent))).isSuccess)

        waitUntil(!isOpen(family.child, in: family.b), "the child in the other window closing")
    }

    func test_closingAParentIsRefusedOverARunningChildInAnotherWindow() throws {
        let family = try childInAnotherWindow()
        try surface(family.child).isBusy = true

        let refusal = try XCTUnwrap(error(try answer(.paneClose, ControlArgs(pane: .token(family.parent)))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.panes.map(\.token), [family.child])
        XCTAssertEqual(refusal.details?.panes.map(\.name), ["review"])
    }

    func test_closingAWindowAsksFirstOverARunningChildInAnotherWindow() throws {
        let family = try childInAnotherWindow()
        XCTAssertTrue(family.a.windowShouldClose(family.a.window))
        try surface(family.child).isBusy = true

        XCTAssertFalse(family.a.windowShouldClose(family.a.window))
    }

    func test_closingAWindowClosesTheChildrenItsPanesStartedInAnotherWindow() throws {
        let family = try childInAnotherWindow()

        family.a.windowWillClose(Notification(name: NSWindow.willCloseNotification))

        waitUntil(!isOpen(family.child, in: family.b), "the child in the other window closing")
    }

    private func childThatIsAnotherWindowsLastTab() throws -> (a: WindowController, b: WindowController, parent: Int) {
        var config = GeneralConfig.builtIn
        config.floats = [
            ToolFloat(
                id: "btop", order: 0, title: "btop", icon: ToolFloatParser.defaultIcon, command: "btop", dir: nil,
                widthFraction: 0.8, heightFraction: 0.8, requiresGitRepo: false, persist: .window,
                toggle: Chord(command: true, shift: true, key: "b"))
        ]
        GeneralConfig.setCurrentForTesting(config)
        let family = try childInAnotherWindow()
        let elsewhere = try XCTUnwrap(everyPane(family.b).first { $0.token != family.child }?.token)
        let tab = try XCTUnwrap(family.b.pane(token: elsewhere)?.tab)
        XCTAssertTrue(
            try answer(.tabClose, ControlArgs(tab: ControlAddress.tab(window: family.b.windowID, tab: tab.raw)))
                .isSuccess)
        XCTAssertEqual(everyPane(family.b).map(\.token), [family.child])
        return (family.a, family.b, family.parent)
    }

    func test_aChildThatIsAnotherWindowsLastTabCountsThatWindowClosing_andItsRunningFloats() throws {
        let family = try childThatIsAnotherWindowsLastTab()
        let before = spawned.count
        family.b.handle(.toggleToolFloat("btop"))
        try XCTUnwrap(spawned.dropFirst(before).first, "opening btop spawns its program").isBusy = true

        let refusal = try XCTUnwrap(error(try answer(.paneClose, ControlArgs(pane: .token(family.parent)))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.closesWindow, true)
        XCTAssertEqual(refusal.details?.floats, ["btop"])
        XCTAssertTrue(refusal.message.contains("close another window"), refusal.message)
    }

    func test_closingAWindowAsksFirstWhenAChildIsAnotherWindowsLastTab() throws {
        let family = try childThatIsAnotherWindowsLastTab()

        XCTAssertFalse(family.a.windowShouldClose(family.a.window))
        let content = try XCTUnwrap(family.a.window.contentView)
        let texts = Self.descendants(of: content).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(
            texts.contains { $0.hasSuffix("It also closes another window.") }, "the confirmation says so: \(texts)")
    }

    func test_removingAWorktreeCountsARunningChildInAnotherWindowOnce() throws {
        let a = makeWindow()
        _ = makeWindow()
        let elsewhere = try token(of: XCTUnwrap(spawned.last))
        let worktree = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-run-\(UUID().uuidString)", isDirectory: true)
        let opened = try openTab(at: worktree, in: a)
        XCTAssertNotNil(a.pane(token: opened), "the worktree tab opened in the first window")
        let child = try start("claude", from: opened, .tab, beside: elsewhere, name: "tests")
        try surface(child).isBusy = true

        let stakes = controllers.map { $0.closeStakes(atPath: worktree) }
        let closes = controllers.reduce(ClosedByRemoval()) {
            $0.adding($1.closedByRemoval(atPath: worktree), isThisWindow: $1 === a)
        }

        XCTAssertEqual(stakes.flatMap(\.panes).map(\.token), [child])
        XCTAssertEqual(closes.stopping, ["tests"])
    }

    func test_removingAWorktreeOpenInTwoWindowsCountsAChildInBothOnlyOnce() throws {
        let a = makeWindow()
        let b = makeWindow()
        let worktree = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-run-\(UUID().uuidString)", isDirectory: true)
        let here = try openTab(at: worktree, in: a)
        let there = try openTab(at: worktree, in: b)
        XCTAssertNotNil(b.pane(token: there), "the second worktree tab opened in the second window")
        let child = try start("claude", from: here, .split, beside: there, name: "tests")
        try surface(child).isBusy = true

        let stakes = controllers.map { $0.closeStakes(atPath: worktree) }
        let closes = controllers.reduce(ClosedByRemoval()) {
            $0.adding($1.closedByRemoval(atPath: worktree), isThisWindow: $1 === a)
        }

        XCTAssertEqual(stakes.flatMap(\.panes).map(\.token), [child])
        XCTAssertEqual(closes.stopping, [])
    }

    func test_aLaunchedPaneExitingClosesItsChildren() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let helper = try start("npm test", from: lead, .split)
        let child = try start("claude", from: helper, .float)
        let exiting = try surface(helper)

        exiting.delegate?.surfaceDidExit(exiting, code: 0)

        waitUntil(!isOpen(child, in: c), "the child closing with its parent's exit")
    }

    func test_anOutlivingChildStaysOpenWithNoParent_andKeepsItsOwnChildren() throws {
        let c = makeWindow()
        let family = try family(in: c, outliving: true)

        _ = try answer(.paneClose, ControlArgs(pane: .token(family.parent)))
        drainMainQueue()

        XCTAssertTrue(isOpen(family.child, in: c))
        XCTAssertTrue(isOpen(family.grandchild, in: c))
        XCTAssertNil(try listed(family.child, in: c).parent, "it claims a parent that closed")
        XCTAssertEqual(try listed(family.grandchild, in: c).parent, family.child)
    }

    func test_anAgentQuittingInAPaneThatStaysOpenClosesNoTabItStarted() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let helper = try start("claude", from: lead, .split)
        let child = try start("claude", from: helper, .tab)
        let quitting = try surface(helper)

        quitting.delegate?.surface(quitting, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()

        XCTAssertTrue(isOpen(helper, in: c))
        XCTAssertTrue(isOpen(child, in: c))
        XCTAssertEqual(try listed(child, in: c).parent, helper)
    }

    func test_aChildThatIsItsTabsLastPaneCountsThatTabsRunningDrawer() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let parent = try start("claude", from: lead, .split, focus: true)
        let child = try start("claude", from: parent, .tab, name: "review")
        let childTab = try XCTUnwrap(c.pane(token: child)?.tab)
        try XCTUnwrap(c.controllerForTesting(tab: childTab)).toggleBottomDrawer()
        let drawer = try XCTUnwrap(spawned.last)
        drawer.isBusy = true

        let refusal = try XCTUnwrap(error(try answer(.paneClose, ControlArgs(pane: .token(parent)))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.panes.map(\.token), [try token(of: drawer)])
        c.handle(.closePane)
        XCTAssertTrue(
            confirmTexts(in: c).contains(
                "Closing this pane will stop the process running in it, including the bottom drawer."),
            "\(confirmTexts(in: c))")
    }

    func test_removingAWorktreeCountsARunningChildItStartedElsewhere() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let worktree = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-run-\(UUID().uuidString)", isDirectory: true)
        let opened = try openTab(at: worktree, in: c)
        let child = try start("claude", from: opened, .tab, beside: lead, name: "review")
        try surface(child).isBusy = true

        let stakes = c.closeStakes(atPath: worktree)

        XCTAssertTrue(stakes.isRunning)
        XCTAssertEqual(stakes.panes.map(\.token), [child])
    }

    func test_theWorktreeRemovalCardNamesARunningChildItStartedElsewhere() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let worktree = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-run-\(UUID().uuidString)", isDirectory: true)
        let opened = try openTab(at: worktree, in: c)
        let child = try start("claude", from: opened, .tab, beside: lead, name: "review")
        try surface(child).isBusy = true
        try surface(child).title = "Reviewing x.swift"

        let closes = c.closedByRemoval(atPath: worktree)
        let card = WorktreeRemovalMessage.items(
            for: Worktree(path: worktree, branch: "feat", head: "0123456789abcdef", isLocked: false),
            state: WorktreeState(files: [], lostCommits: 0), carried: [], closes: closes)

        XCTAssertEqual(closes.stopping, ["review"])
        XCTAssertTrue(
            card.contains { $0.mark == .warning && $0.text.map(\.text).joined() == "Stops review in other tabs" },
            "\(card.map { $0.text.map(\.text).joined() })")
    }

    func test_aChildThatIsItsTabsLastPaneCountsThatTabsRunningFloat() throws {
        let c = makeWindow()
        c.floatsForTesting.probeRepo = {
            $2(.root($0))
            return .init()
        }
        let lead = try token(of: XCTUnwrap(spawned.first))
        let parent = try start("claude", from: lead, .split)
        let child = try start("claude", from: parent, .tab)
        let leadTab = try XCTUnwrap(c.pane(token: lead)?.tab)
        c.selectTab(try XCTUnwrap(c.pane(token: child)?.tab))
        let before = spawned.count
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        try XCTUnwrap(spawned.dropFirst(before).first, "opening Scratch spawns a shell").isBusy = true
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.selectTab(leadTab)

        let refusal = try XCTUnwrap(error(try answer(.paneClose, ControlArgs(pane: .token(parent)))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.floats, [ToolFloat.scratch.title])
    }

    func test_aNameReachesThePane_andItsListingCarriesWhatRunRecorded() throws {
        let c = makeWindow()
        let lead = try token(of: XCTUnwrap(spawned.first))
        let helper = try start("claude", from: lead, .tab, name: "review")

        XCTAssertEqual(try resolve(.name("review"), from: nil).get(), helper)
        let got = try listed(helper, in: c)
        XCTAssertEqual(got.name, "review")
        XCTAssertEqual(got.parent, lead)
    }
}
