import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class CollapsedWorkspacePickerTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var surfaces: [RecordingSurface] = []
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        Motion.isReduceMotionEnabled = { true }
        WindowController.isPresent = { _ in true }
        SidebarController.resetLastChoiceForTesting()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.surfaces.append(surface)
            return surface
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-lead-picker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        SSHHostStatusCenter.shared.setConnected(false, host: SSHHostID(alias: "prod"))
        SSHHostStatusCenter.shared.setReachable(false, host: SSHHostID(alias: "prod"))
        SSHHostStatusCenter.shared.setReachable(false, host: SSHHostID(alias: "stage"))
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        surfaces = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        WindowController.isPresent = originalPresence
        SidebarController.resetLastChoiceForTesting()
        GeneralConfig.setCurrentForTesting(originalConfig)
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func collapsedWindow(workspaces names: [String]) throws -> (WindowController, [WorkspaceID]) {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(c)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        var ids: [WorkspaceID] = []
        for name in names {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            ids.append(c.addWorkspaceForTesting(name: name, folder: folder))
        }
        if let first = ids.first { c.activateWorkspaceForTesting(first) }
        c.handle(.toggleSidebar)
        c.containerForTesting.layoutSubtreeIfNeeded()
        return (c, ids)
    }

    private func press(_ lead: CollapsedSidebarLead) throws {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: lead.convert(NSPoint(x: lead.bounds.midX, y: lead.bounds.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: lead.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        lead.mouseDown(with: event)
    }

    private func key(_ code: UInt16, _ text: String, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    private func escape(in window: NSWindow) throws -> NSEvent { try key(53, "\u{1b}", in: window) }

    private static func row(
        _ name: String, nested: Bool = false, current: Bool = false, detail: String? = nil
    ) -> SidebarRowItem {
        SidebarRowItem(
            id: .ghost(name), variant: nested ? .nested(.workspaceWorktree) : .leading(.workspace), name: name,
            detail: detail, number: nil, isActive: current, makesWorktrees: false)
    }

    private func standaloneLead(_ rows: [SidebarRowItem]) -> CollapsedSidebarLead {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.borderless], backing: .buffered,
            defer: false)
        let lead = CollapsedSidebarLead()
        lead.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(lead)
        lead.setWorkspaceName("alpha")
        lead.setItems(rows: rows, hosts: [])
        lead.frame = NSRect(x: 20, y: 40, width: lead.contentWidth, height: ChromeMetrics.Height.sm)
        return lead
    }

    private func listedText(in c: WindowController) -> [String] {
        func labels(in view: NSView) -> [String] {
            view.subviews.flatMap { (($0 as? NSTextField).map { [$0.stringValue] } ?? []) + labels(in: $0) }
        }
        guard let card = c.window.contentView?.subviews.last(where: { $0 is ShadowCardView }) else { return [] }
        return labels(in: card)
    }

    private func titles(_ lead: CollapsedSidebarLead) -> [String] { lead.rowViewsForTesting.map(\.title) }

    func test_clickingTheName_opensTheSidebarsRows_markingTheCurrentOne() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha", "beta"])
        let lead = c.sidebarForTesting.lead

        try press(lead)

        XCTAssertTrue(lead.isPopoverOpen)
        XCTAssertEqual(
            titles(lead), c.sidebarForTesting.view.rowsForTesting.map(\.titleForTesting), "the list mirrors the sidebar"
        )
        let alpha = try XCTUnwrap(lead.rowViewsForTesting.first { $0.title == "alpha" })
        XCTAssertEqual(alpha.content.titleSuffix, RepoPickerOverlay.State.current.rawValue)
        XCTAssertNil(alpha.content.trailing, "no check mark, and no space held for one")
        XCTAssertEqual(alpha.accessibilityValue() as? String, RepoPickerOverlay.State.current.rawValue)
        XCTAssertNil(lead.rowViewsForTesting.first { $0.title == "beta" }?.content.titleSuffix)
    }

    func test_aLongName_widensTheCardToTheSidebarsWidth_andNoFurther() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha", String(repeating: "workspace-", count: 8)])
        let lead = c.sidebarForTesting.lead

        try press(lead)

        XCTAssertEqual(lead.listCardSizeForTesting.width, SidebarView.width)
    }

    func test_choosingARow_switchesToItsWorkspace_andClosesTheList() throws {
        let (c, ids) = try collapsedWindow(workspaces: ["alpha", "beta"])
        let lead = c.sidebarForTesting.lead
        try press(lead)

        try sendClick(to: try XCTUnwrap(lead.rowViewsForTesting.first { $0.title == "beta" }))

        XCTAssertEqual(c.activeWorkspaceIDForTesting, ids[1])
        XCTAssertFalse(lead.isPopoverOpen)
        XCTAssertFalse(c.sidebarForTesting.isShown, "the sidebar never opened")
    }

    func test_escape_clearsTheQueryFirst_thenCloses_andHandsFocusBackToThePane() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha", "beta"])
        let lead = c.sidebarForTesting.lead
        let pane = try XCTUnwrap(c.focusedPanelForTesting)
        try press(lead)
        lead.typeForTesting("be")

        NSApp.sendEvent(try escape(in: c.window))
        XCTAssertEqual(lead.queryForTesting, "")
        XCTAssertTrue(lead.isPopoverOpen, "the first Escape clears the query")

        NSApp.sendEvent(try escape(in: c.window))
        XCTAssertFalse(lead.isPopoverOpen)
        let responder = try XCTUnwrap(c.window.firstResponder as? NSView)
        XCTAssertTrue(responder.isDescendant(of: pane), "focus is back in the pane, not on the name")
    }

    func test_typing_filtersTheRows_andReturnSwitchesToTheMatch() throws {
        let (c, ids) = try collapsedWindow(workspaces: ["alpha", "beta", "gamma"])
        let lead = c.sidebarForTesting.lead
        try press(lead)

        lead.typeForTesting("gam")

        XCTAssertEqual(titles(lead), ["gamma"])
        XCTAssertTrue(lead.fieldCommandForTesting(#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, ids[2])
    }

    func test_aQuery_landsTheCursorOnTheFirstMatchThatIsNotCurrent() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha", "alpine"])
        let lead = c.sidebarForTesting.lead
        try press(lead)

        lead.typeForTesting("alp")

        XCTAssertEqual(lead.highlightedTitleForTesting, "alpine")
    }

    func test_aQueryMatchingOnlyAWorktree_landsOnTheWorktree_notItsParent() throws {
        let lead = standaloneLead([
            Self.row("alpha", current: true), Self.row("zen-term"), Self.row("polish-pass", nested: true),
        ])
        try press(lead)

        lead.typeForTesting("polish")

        XCTAssertEqual(titles(lead), ["zen-term", "polish-pass"], "the worktree keeps its workspace above it")
        XCTAssertEqual(lead.highlightedTitleForTesting, "polish-pass")
    }

    func test_aLongerQuery_movesTheCursorOffAParentThatStoppedMatching() throws {
        let lead = standaloneLead([
            Self.row("alpha", current: true), Self.row("beta"), Self.row("beta-fix", nested: true),
        ])
        try press(lead)
        lead.typeForTesting("beta")
        XCTAssertEqual(lead.highlightedTitleForTesting, "beta")

        lead.typeForTesting("beta-fix")

        XCTAssertEqual(titles(lead), ["beta", "beta-fix"], "the parent stays listed above its worktree")
        XCTAssertEqual(lead.highlightedTitleForTesting, "beta-fix")
    }

    func test_rowsChangingUnderAnOpenList_keepTheCursorOnItsRow() throws {
        let rows = [Self.row("alpha", current: true), Self.row("beta"), Self.row("gamma")]
        let lead = standaloneLead(rows)
        try press(lead)
        lead.moveHighlightForTesting(1)
        lead.moveHighlightForTesting(1)
        XCTAssertEqual(lead.highlightedTitleForTesting, "gamma")

        lead.setItems(rows: [rows[0], Self.row("beta", detail: "main"), rows[2]], hosts: [])

        XCTAssertEqual(lead.highlightedTitleForTesting, "gamma")
    }

    func test_theNamesBox_keepsItsRestingWidth_whileTheListIsOpen() throws {
        let lead = standaloneLead([Self.row("alpha", current: true)])
        let resting = lead.contentWidth

        try press(lead)

        XCTAssertEqual(lead.contentWidth, resting, "a render while open would narrow the box to the colonless title")
    }

    func test_openingFromTheKeyboard_reportsTheListOpen() throws {
        let lead = standaloneLead([Self.row("alpha", current: true)])
        var opened = false
        lead.onListOpened = { opened = true }
        lead.window?.makeFirstResponder(lead)

        lead.keyDown(with: try key(36, "\r", in: try XCTUnwrap(lead.window)))

        XCTAssertTrue(lead.isPopoverOpen)
        XCTAssertTrue(opened)
    }

    func test_theLeadLaysOutDockedAndCollapsed_withoutAConstraintConflict() {
        let conflicts = constraintConflicts {
            let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
            controllers.append(c)
            c.mountAndStart()
            c.window.contentView?.layoutSubtreeIfNeeded()
            c.handle(.toggleSidebar)
            c.window.contentView?.layoutSubtreeIfNeeded()
        }

        XCTAssertEqual(conflicts, [], "a docked lead is zero wide, and its pins must give way")
    }

    func test_noMatch_saysSo() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha"])
        let lead = c.sidebarForTesting.lead
        try press(lead)

        lead.typeForTesting("zzz")

        XCTAssertTrue(lead.rowViewsForTesting.isEmpty)
        XCTAssertTrue(listedText(in: c).contains("No open workspace matches"))
    }

    func test_onlyConnectedHostsList_underTheirHeading() throws {
        var config = GeneralConfig.builtIn
        config.sshHosts = [SSHHostEntry(alias: "prod"), SSHHostEntry(alias: "stage")]
        GeneralConfig.setCurrentForTesting(config)
        let (c, _) = try collapsedWindow(workspaces: ["alpha"])
        let lead = c.sidebarForTesting.lead
        SSHHostStatusCenter.shared.setReachable(true, host: SSHHostID(alias: "stage"))

        try press(lead)
        XCTAssertFalse(titles(lead).contains("stage"), "a host that is online but not connected stays out")
        XCTAssertFalse(titles(lead).contains("prod"))
        XCTAssertFalse(listedText(in: c).contains(SidebarView.hostsTitle), "no heading without a host")
        lead.closeList()

        SSHHostStatusCenter.shared.setConnected(true, host: SSHHostID(alias: "prod"))
        try press(lead)

        XCTAssertEqual(titles(lead).last, "prod")
        XCTAssertFalse(titles(lead).contains("stage"))
        XCTAssertTrue(listedText(in: c).contains(SidebarView.hostsTitle))
    }

    func test_onlyTheNamesBoxTakesClicks_notTheToggleBesideIt() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha"])
        let sidebar = c.sidebarForTesting
        let container = c.containerForTesting
        let toggle = sidebar.windowToggleForTesting
        func hit(_ view: NSView) -> NSView? {
            let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: container)
            return container.hitTest(container.superview?.convert(center, from: container) ?? center)
        }

        XCTAssertTrue(hit(toggle)?.isDescendant(of: toggle) == true, "the toggle keeps its clicks")
        XCTAssertTrue(hit(sidebar.lead) === sidebar.lead, "the name takes its own")
    }

    func test_anOpenList_keepsTheEdgeRevealAway_andDockingClosesIt() throws {
        let (c, _) = try collapsedWindow(workspaces: ["alpha"])
        let sidebar = c.sidebarForTesting
        XCTAssertFalse(sidebar.edgeReveal.isSuppressed(), "precondition: the edge would reveal")
        try press(sidebar.lead)

        XCTAssertTrue(sidebar.edgeReveal.isSuppressed(), "the reveal card would cover the open list")

        c.handle(.toggleSidebar)

        XCTAssertTrue(sidebar.isDocked)
        XCTAssertFalse(sidebar.lead.isPopoverOpen)
    }
}
