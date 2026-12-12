import AppKit
import PaneKit
import ServerKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SidebarInteractionTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var surfaces: [RecordingSurface] = []
    private var interceptors: [KeyInterceptor] = []
    private var root: URL!
    private var originalConfig: GeneralConfig!

    private static let paneGap: CGFloat = 12

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.panelGap = Self.paneGap
        GeneralConfig.setCurrentForTesting(config)
        Motion.isReduceMotionEnabled = { true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.surfaces.append(surface)
            return surface
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-sidebar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeController(initialCWD: URL? = nil) -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: initialCWD)
        controllers.append(controller)
        controller.mountAndStart()
        return controller
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func click(_ button: IconButton) throws {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: button.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
        button.mouseDown(with: event)
    }

    private func click(_ row: NavRow) throws { try sendClick(to: row) }

    private func modals<T: NSView>(_ type: T.Type, in controller: WindowController) -> [T] {
        descendants(of: controller.containerForTesting).compactMap { $0 as? T }
    }

    func test_toggle_collapses_andDocksAgain() throws {
        let controller = makeController()
        let sidebar = controller.sidebarForTesting

        try click(sidebar.liveToggleForTesting)

        XCTAssertFalse(sidebar.isDocked)

        try click(sidebar.liveToggleForTesting)

        XCTAssertTrue(sidebar.isDocked)
    }

    private func contentWidth(_ controller: WindowController) -> CGFloat {
        controller.window.contentRect(forFrameRect: controller.window.frame).width
    }

    func test_togglingAWindowTooNarrowToDock_floatsInsteadOfShovingItWider() throws {
        let controller = makeController()
        controller.handle(.toggleSidebar)
        controller.window.setContentSize(controller.window.contentMinSize)
        let narrow = contentWidth(controller)

        controller.handle(.toggleSidebar)

        XCTAssertFalse(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(controller.sidebarForTesting.isRevealed, "too narrow to dock, so the toggle floats it")
        XCTAssertEqual(contentWidth(controller), narrow, "and the window is left the size the user chose")
    }

    func test_theWindowMinimum_neverGrowsToFitTheSidebar() throws {
        let controller = makeController()
        let minimum = controller.window.contentMinSize.width

        controller.handle(.toggleSidebar)

        XCTAssertEqual(controller.window.contentMinSize.width, minimum)
    }

    func test_shrinkingBelowTheDockableWidth_yieldsTheDockedSidebar() throws {
        let controller = makeController()
        XCTAssertTrue(controller.sidebarForTesting.isDocked)

        controller.window.setContentSize(
            NSSize(width: SidebarController.minimumDockableWidth - 1, height: 800))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification))

        XCTAssertFalse(controller.sidebarForTesting.isDocked, "the sidebar yields rather than the window refusing")
        XCTAssertFalse(controller.sidebarForTesting.isRevealed, "yielding gives the panes the room, it does not float")
    }

    func test_collapsedLead_namesTheActiveWorkspace() throws {
        let controller = makeController()
        controller.handle(.toggleSidebar)

        XCTAssertEqual(controller.sidebarForTesting.lead.workspaceNameForTesting, "\(PathDisplay.homeName):")
    }

    func test_ctrlCmdS_throughTheInterceptor_togglesTheSidebar() throws {
        let controller = makeController()
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                windowNumber: 0, context: nil, characters: "\u{13}", charactersIgnoringModifiers: "s",
                isARepeat: false, keyCode: 1))

        XCTAssertNil(keys.route(event), "⌃⌘S is claimed, not passed to the pane")
        XCTAssertFalse(controller.sidebarForTesting.isDocked)

        XCTAssertNil(keys.route(event))
        XCTAssertTrue(controller.sidebarForTesting.isDocked)
    }

    private func press(
        _ key: String, _ flags: NSEvent.ModifierFlags, keyCode: UInt16, in controller: WindowController
    ) throws {
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                keyCode: keyCode))
        XCTAssertNil(keys.route(event), "the shortcut is claimed, not passed to the pane")
    }

    private func hiding(_ buttons: Set<ToolbarButton>) {
        var config = GeneralConfig.current
        config.hiddenToolbarButtons = buttons
        GeneralConfig.setCurrentForTesting(config)
    }

    func test_hidingCommandPalette_hidesItsFooterButton_andItsShortcutStillWorks() throws {
        hiding([.commandPalette])
        let controller = makeController()

        XCTAssertTrue(controller.sidebarForTesting.footer.paletteButtonForTesting.isHidden)
        XCTAssertFalse(controller.sidebarForTesting.view.settingsButtonForTesting.isHidden)
        try press("p", [.command, .shift], keyCode: 35, in: controller)
        XCTAssertEqual(modals(CommandPaletteOverlay.self, in: controller).count, 1)
    }

    func test_turningWindowChromeOff_hidesTheSettingsButton_andItsShortcutStillWorks() throws {
        var config = GeneralConfig.current
        config.windowChrome = false
        GeneralConfig.setCurrentForTesting(config)
        let controller = makeController()

        XCTAssertTrue(controller.sidebarForTesting.view.settingsButtonForTesting.isHidden)
        try press(",", [.command], keyCode: 43, in: controller)
        XCTAssertEqual(modals(SettingsOverlay.self, in: controller).count, 1)
    }

    func test_footerPaletteButton_opensTheCommandPalette() throws {
        let controller = makeController()

        try click(controller.sidebarForTesting.footer.paletteButtonForTesting)

        XCTAssertEqual(modals(CommandPaletteOverlay.self, in: controller).count, 1)
        XCTAssertTrue(controller.sidebarForTesting.footer.paletteButtonForTesting.isActive)
    }

    func test_headerSettingsButton_opensSettings() throws {
        let controller = makeController()

        try click(controller.sidebarForTesting.view.settingsButtonForTesting)

        XCTAssertEqual(modals(SettingsOverlay.self, in: controller).count, 1)
        XCTAssertTrue(controller.sidebarForTesting.view.settingsButtonForTesting.isActive)
    }

    func test_toolbar_noLongerCarriesThePaletteButton() throws {
        let controller = makeController()

        XCTAssertFalse(controller.dockForTesting.visibleLayoutForTesting.contains("Command palette"))
    }

    func test_newWindow_opensTheWayTheLastToggleLeftOne() throws {
        let first = makeController()
        first.handle(.toggleSidebar)

        let second = makeController()

        XCTAssertFalse(second.sidebarForTesting.isDocked)
    }

    func test_rows_listTheWindowsWorkspaces() throws {
        let controller = makeController()
        let other = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.activateWorkspaceForTesting(other)

        let rows = controller.sidebarForTesting.view.rowsForTesting
        XCTAssertEqual(rows.count, 2)
    }

    func test_focusedRow_entersOnTheActiveWorkspace_andArrowsMoveItWithinTheRows() throws {
        let controller = makeController()
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        _ = controller.addWorkspaceForTesting(name: "web", folder: root)
        controller.window.makeKeyAndOrderFront(nil)
        let rows = controller.sidebarForTesting.view.rowsForTesting

        controller.sidebarForTesting.focusActiveRow()
        XCTAssertTrue(controller.window.firstResponder === rows[0], "entry lands on the active workspace")

        for expected in [1, 2, 2] {
            controller.window.sendEvent(key(.down, in: controller))
            XCTAssertTrue(controller.window.firstResponder === rows[expected], "↓ lands on row \(expected)")
        }
        for expected in [1, 0, 0] {
            controller.window.sendEvent(key(.up, in: controller))
            XCTAssertTrue(controller.window.firstResponder === rows[expected], "↑ lands on row \(expected)")
        }
    }

    func test_foldingAwayTheFocusedRow_handsFocusBack_andEntryLandsOnlyOnTheActiveRow() throws {
        let suite = "zenterm-sidebar-folds-\(UUID().uuidString)"
        let originalFolds = SidebarFolds.shared
        SidebarFolds.shared = SidebarFolds(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            SidebarFolds.shared = originalFolds
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let controller = makeController()
        let first = try XCTUnwrap(controller.activeWorkspaceIDForTesting)
        let api = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        controller.activateWorkspaceForTesting(first)
        let view = controller.sidebarForTesting.view
        XCTAssertTrue(view.focusStop(.row(.workspace(api))))

        SidebarFolds.shared.setFolded(true, SidebarFolds.thisMac)
        XCTAssertFalse(controller.window.firstResponder is NavRow, "focus stayed on a folded row")

        XCTAssertFalse(view.focusStop(.row(.workspace(api))))
        XCTAssertFalse(controller.window.firstResponder is NavRow, "a saved focus target landed on a folded row")

        controller.sidebarForTesting.focusActiveRow()
        XCTAssertEqual(view.focusedRow, .workspace(first), "the fold keeps the active row")
    }

    func test_hidingAMachine_renumbersTheShownRows_andNextWorkspaceSkipsItsWorkspaces() throws {
        let controller = makeController()
        let first = controller.activeWorkspaceIDForTesting
        let api = controller.addWorkspaceForTesting(name: "api", folder: root, machine: "id-air")
        let web = controller.addWorkspaceForTesting(name: "web", folder: root, machine: "id-air")
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        controller.activateWorkspaceForTesting(api)

        controller.sidebarForTesting.toggleMachine(at: 0)

        let shortcuts = controller.sidebarForTesting.view.rowsForTesting.map { $0.tooltip?.shortcutForTesting }
        XCTAssertEqual(
            shortcuts,
            [
                CommandCatalog.spec(for: .selectWorkspace(1)).shortcut,
                CommandCatalog.spec(for: .selectWorkspace(2)).shortcut,
            ])
        controller.handle(.nextWorkspace)
        XCTAssertEqual(controller.activeWorkspaceIDForTesting, web)
        controller.handle(.nextWorkspace)
        XCTAssertEqual(controller.activeWorkspaceIDForTesting, api, "this Mac's hidden workspace is skipped")
        XCTAssertNotEqual(controller.activeWorkspaceIDForTesting, first)
    }

    func test_aShortcutIntoAFoldedSection_movesTheCurrentFillWithoutASlide() throws {
        let suite = "zenterm-sidebar-folds-\(UUID().uuidString)"
        let originalFolds = SidebarFolds.shared
        SidebarFolds.shared = SidebarFolds(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            SidebarFolds.shared = originalFolds
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let controller = makeController()
        let first = try XCTUnwrap(controller.activeWorkspaceIDForTesting)
        let api = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        controller.activateWorkspaceForTesting(first)
        controller.window.contentView?.layoutSubtreeIfNeeded()
        SidebarFolds.shared.setFolded(true, SidebarFolds.thisMac)
        Motion.isReduceMotionEnabled = { false }

        controller.activateWorkspaceForTesting(api)

        XCTAssertFalse(controller.sidebarForTesting.view.fillSlideForTesting.isSlidingForTesting(.current))
    }

    func test_clickingARow_neverGivesItTheKeyboard() throws {
        let controller = makeController()
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        let apiPane = try XCTUnwrap(surfaces.last)
        controller.window.makeKeyAndOrderFront(nil)
        try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface).focus()
        let row = controller.sidebarForTesting.view.rowsForTesting[1]

        try sendClick(to: row)

        XCTAssertTrue(
            controller.window.firstResponder === apiPane.view, "the click switches, and the pane has the keys")
        XCTAssertFalse(row.acceptsFirstResponder, "AppKit would otherwise promote the clicked row itself")
    }

    func test_strayKeys_inTheSidebar_behaveLikeAList() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let recorder = KeyRecorder()
        recorder.nextResponder = controller.window.nextResponder
        controller.window.nextResponder = recorder
        controller.sidebarForTesting.focusActiveRow()
        let row = try XCTUnwrap(controller.sidebarForTesting.view.rowsForTesting.first)

        for (code, text, flags) in [
            (UInt16(48), "\t", NSEvent.ModifierFlags()), (48, "\u{19}", [.shift]),
            (123, "\u{F702}", [.function, .numericPad]), (124, "\u{F703}", [.function, .numericPad]),
        ] {
            controller.window.sendEvent(typed(code, text, flags, in: controller))
            XCTAssertTrue(controller.window.firstResponder === row, "key \(code) leaves focus on the row")
        }
        XCTAssertEqual(recorder.keyCodes, [], "Tab, ⇧Tab, ← and → do nothing")

        controller.window.sendEvent(typed(0, "a", [], in: controller))
        controller.window.sendEvent(typed(49, " ", [], in: controller))
        XCTAssertEqual(recorder.keyCodes, [0], "a letter goes unhandled, so AppKit beeps; Space opens the row menu")
    }

    private final class KeyRecorder: NSResponder {
        var keyCodes: [UInt16] = []
        override func keyDown(with event: NSEvent) { keyCodes.append(event.keyCode) }
    }

    private func typed(
        _ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags, in controller: WindowController
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: controller.window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }

    func test_cmdW_fromTheSidebar_closesThePaneItCameFrom_andFocusLandsOnAPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let left = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.handle(.splitVertical)
        let right = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.sidebarForTesting.focusActiveRow()

        try press("w", [.command], keyCode: 13, in: controller)

        XCTAssertTrue(right.terminated, "⌘W closes the pane the sidebar came from")
        XCTAssertFalse(left.terminated)
        XCTAssertTrue(controller.window.firstResponder === left.view)
    }

    func test_cmdW_fromTheSidebar_onALastPane_landsOnTheNextTabsPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let first = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.newTabForTesting()
        let second = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.sidebarForTesting.focusActiveRow()

        try press("w", [.command], keyCode: 13, in: controller)

        XCTAssertTrue(second.terminated)
        XCTAssertTrue(controller.window.firstResponder === first.view)
    }

    func test_focusedRowsWorkspaceClosing_returnsFocusToThePane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        let background = try XCTUnwrap(surfaces.last)
        try nav(.left, in: controller)
        controller.window.sendEvent(key(.down, in: controller))
        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting[1])

        background.delegate?.surfaceDidExit(background, code: 0)

        XCTAssertEqual(controller.sidebarForTesting.view.rowsForTesting.count, 1, "the api workspace closed")
        XCTAssertTrue(controller.window.firstResponder === pane.view)
    }

    func test_cmdCtrlW_onTheFocusedRow_closesItsWorkspace_andFocusLandsOnTheNeighboursPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let api = controller.addWorkspaceForTesting(name: "api", folder: root)
        let apiSurface = try XCTUnwrap(surfaces.last)
        controller.sidebarForTesting.focusActiveRow()
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)

        try press("w", [.command, .control], keyCode: 13, in: controller)

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, api)
        XCTAssertFalse(controller.sidebarForTesting.hasFocus)
        XCTAssertTrue(controller.window.firstResponder === apiSurface.view)
    }

    func test_return_onAFocusedRow_switchesToItsWorkspace_andFocusesItsPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let api = controller.addWorkspaceForTesting(name: "api", folder: root)
        let apiSurface = try XCTUnwrap(surfaces.last)

        controller.sidebarForTesting.focusActiveRow()
        controller.window.sendEvent(key(.down, in: controller))
        controller.window.sendEvent(key(.return, in: controller))

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, api)
        XCTAssertTrue(controller.window.firstResponder === apiSurface.view)
    }

    func test_return_onTheActiveRow_returnsFocusToItsPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let home = controller.activeWorkspaceIDForTesting
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)

        controller.sidebarForTesting.focusActiveRow()
        controller.window.sendEvent(key(.return, in: controller))

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, home)
        XCTAssertTrue(controller.window.firstResponder === pane.view, "↵ on the workspace you're in goes back to it")
    }

    func test_escape_returnsFocusToThePaneItCameFrom() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        controller.sidebarForTesting.focusActiveRow()
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)
        controller.window.sendEvent(key(.escape, in: controller))

        XCTAssertFalse(controller.sidebarForTesting.hasFocus)
        XCTAssertTrue(controller.window.firstResponder === pane.view)
    }

    func test_escape_returnsFocusToTheDrawerItCameFrom() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        XCTAssertTrue(controller.window.firstResponder === drawer.view, "opening the drawer focuses it")

        controller.sidebarForTesting.focusActiveRow()
        controller.window.sendEvent(key(.escape, in: controller))

        XCTAssertTrue(controller.window.firstResponder === drawer.view)
    }

    func test_cmdOptLeft_fromTheLeftmostPane_focusesTheSidebar_andCmdOptRightReturns() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        try nav(.left, in: controller)
        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting.first)

        try nav(.right, in: controller)
        XCTAssertTrue(controller.window.firstResponder === pane.view)
    }

    func test_cmdOptLeft_reachesTheSidebarOnlyFromTheLeftColumn_andReturnsToThatPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let left = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.handle(.splitVertical)
        let right = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        XCTAssertFalse(left === right, "the split focuses the new pane")
        XCTAssertTrue(controller.window.firstResponder === right.view)

        controller.containerForTesting.layoutSubtreeIfNeeded()
        try nav(.left, in: controller)
        XCTAssertTrue(controller.window.firstResponder === left.view, "a pane to the left wins over the sidebar")

        try nav(.left, in: controller)
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)

        try nav(.right, in: controller)
        XCTAssertTrue(controller.window.firstResponder === left.view, "focus goes back to the pane it came from")
    }

    func test_cmdOptLeft_fromTheBottomDrawer_focusesTheSidebar_andCmdOptRightReturnsToIt() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)

        try nav(.left, in: controller)
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)

        try nav(.right, in: controller)
        XCTAssertTrue(controller.window.firstResponder === drawer.view)
    }

    func test_navLeftIntoTheSidebar_blursThePaneBelowTheSeam_andNavRightRestoresIt() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        try nav(.left, in: controller)
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)
        XCTAssertEqual(pane.focusRenders.last, false, "the sidebar holds the keyboard, so the cursor stops blinking")

        try nav(.right, in: controller)
        XCTAssertEqual(pane.focusRenders.last, true)
    }

    func test_navLeftIntoTheSidebar_fromTheBottomDrawer_blursIt() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)

        try nav(.left, in: controller)
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)
        XCTAssertEqual(drawer.focusRenders.last, false)

        try nav(.right, in: controller)
        XCTAssertEqual(drawer.focusRenders.last, true)
    }

    func test_clickingAPane_fromTheSidebar_givesItBackItsCursor() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.splitVertical)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)
        pane.focus()
        controller.sidebarForTesting.focusActiveRow()
        XCTAssertTrue(controller.sidebarForTesting.hasFocus, "precondition: the sidebar took the keyboard")

        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
        panel.mouseDown(with: event)

        XCTAssertFalse(controller.sidebarForTesting.hasFocus)
        XCTAssertEqual(pane.focusRenders.last, true)
    }

    func test_openingScratch_fromTheSidebar_showsTheFloatFocused() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.sidebarForTesting.focusActiveRow()
        XCTAssertTrue(controller.sidebarForTesting.hasFocus)

        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))

        let float = try XCTUnwrap(controller.floatsForTesting.shownSurface as? RecordingSurface)
        XCTAssertTrue(controller.window.firstResponder === float.view)
        XCTAssertEqual(float.focusRenders.last, true)
        let tookResponder = try XCTUnwrap(float.focusRenders.firstIndex(of: true))
        XCTAssertFalse(
            float.focusRenders[tookResponder...].contains(false),
            "a same-turn blur between two focuses leaves libghostty's blink timer stopped")
    }

    func test_clickingAnOpenFloat_fromTheSidebar_givesItBackItsCursor() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let float = try XCTUnwrap(controller.floatsForTesting.shownSurface as? RecordingSurface)
        controller.sidebarForTesting.focusActiveRow()
        XCTAssertEqual(float.focusRenders.last, false, "precondition: the sidebar took the float's cursor")

        controller.window.makeFirstResponder(float.view)
        float.delegate?.surfaceWantsFocus(float)

        XCTAssertFalse(controller.sidebarForTesting.hasFocus)
        XCTAssertEqual(float.focusRenders.last, true)
    }

    func test_nvimNavigatorFocusLeft_fromTheLeftmostPane_focusesTheSidebar() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()
        let token = try XCTUnwrap(pane.lastConfig?.environment["ZEN_PANE"].flatMap { Int($0) })

        NavRegistry.shared.route(focus: token, .left)

        XCTAssertTrue(controller.sidebarForTesting.hasFocus)
    }

    func test_cmdOptUpDownLeft_fromTheSidebar_sayThereIsNoPane_andKeepFocus() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.sidebarForTesting.focusActiveRow()
        let row = try XCTUnwrap(controller.sidebarForTesting.view.rowsForTesting.first)

        for (direction, word) in [(Direction.up, "up"), (.down, "down"), (.left, "left")] {
            try nav(direction, in: controller)
            XCTAssertTrue(controller.window.firstResponder === row, "⌘⌥ \(word) keeps the row")
            XCTAssertTrue(showsToast("No pane \(word) to focus", in: controller), word)
        }
    }

    func test_nvimNavigatorFocusLeft_fromABackgroundTab_leavesTheSidebarAlone() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let stale = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        let token = try XCTUnwrap(stale.lastConfig?.environment["ZEN_PANE"].flatMap { Int($0) })
        controller.newTabForTesting()
        let current = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        XCTAssertTrue(controller.window.firstResponder === current.view)

        NavRegistry.shared.route(focus: token, .left)

        XCTAssertFalse(controller.sidebarForTesting.hasFocus, "a late command from a tab you left moves nothing")
        XCTAssertTrue(controller.window.firstResponder === current.view)
    }

    func test_cmdOptLeft_withTheSidebarCollapsed_keepsFocus_andSaysThereIsNoPane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        try nav(.left, in: controller)

        XCTAssertTrue(controller.window.firstResponder === pane.view)
        XCTAssertTrue(showsToast("No pane left to focus\nPress ⌘⌃S to show the sidebar.", in: controller))
    }

    func test_cmdOptLeft_endsScrollMode_soArrowsReachTheRows() throws {
        let controller = makeController()
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.window.makeKeyAndOrderFront(nil)
        let keys = interceptor(for: controller)
        controller.handle(.toggleScrollMode)
        XCTAssertNotNil(keys.modeHandler, "scroll mode claims plain keys")

        XCTAssertNil(keys.route(navEvent(.left, [.command, .option], in: controller)))
        let down = key(.down, in: controller)
        XCTAssertTrue(keys.route(down) === down, "↓ passes the interceptor to the row")
        controller.window.sendEvent(down)

        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting[1])
    }

    func test_ctrlBoundNav_fromTheSidebar_returnsEvenWhenThePaneRunsVim() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()
        let token = try XCTUnwrap(pane.lastConfig?.environment["ZEN_PANE"].flatMap { Int($0) })
        NavRegistry.shared.setVim(token: token, true)
        defer { NavRegistry.shared.setVim(token: token, false) }
        let keys = interceptor(for: controller)
        keys.setKeymap([Chord(control: true, key: "→"): .navRight])
        keys.passThroughGuard = {
            controller.passesThrough($0, as: $1, firstResponder: controller.window.firstResponder)
        }
        XCTAssertTrue(controller.focusedPaneIsVim)

        controller.sidebarForTesting.focusActiveRow()
        XCTAssertNil(keys.route(navEvent(.right, [.control], in: controller)), "the sidebar has no vim to defer to")

        XCTAssertTrue(controller.window.firstResponder === pane.view)
    }

    func test_focusSidebar_isUnboundByDefault_andParsesFromConfig() {
        XCTAssertFalse(KeymapDefaults.map.values.contains(.focusSidebar))
        XCTAssertEqual(KeyInterceptor.ReservedChord(token: "focus_sidebar"), .focusSidebar)
    }

    func test_focusSidebar_boundToAChord_focusesTheActiveRow() throws {
        let controller = makeController()
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.window.makeKeyAndOrderFront(nil)
        let keys = interceptor(for: controller)
        keys.setKeymap([Chord(command: true, control: true, key: "e"): .focusSidebar])
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, characters: "\u{05}",
                charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14))

        XCTAssertNil(keys.route(event))

        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting.first)
    }

    func test_focusSidebar_whileCollapsed_docksTheSidebar_andFocusesTheActiveRow() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface).focus()

        controller.handle(.focusSidebar)

        XCTAssertTrue(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting.first)
    }

    func test_yieldingANarrowWindow_handsTheKeyboardBackToThePane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        controller.handle(.focusSidebar)
        let sidebar = controller.sidebarForTesting
        XCTAssertTrue(sidebar.hasFocus, "premise: the keyboard is in the rows")

        controller.window.setContentSize(controller.window.contentMinSize)

        XCTAssertFalse(sidebar.isDocked)
        XCTAssertTrue(
            controller.window.firstResponder === pane.view,
            "the rows it was in are gone, so the keyboard goes back to the pane rather than nowhere")
    }

    func test_narrowingTheWindowMidDock_leavesNoCardStandingOverThePanes() throws {
        Motion.isReduceMotionEnabled = { false }
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        try click(sidebar.liveToggleForTesting)
        landings.land()
        XCTAssertTrue(sidebar.view.isHidden, "the collapse lands before the pointer reaches the edge")
        sidebar.reveal()
        try click(sidebar.liveToggleForTesting)
        XCTAssertTrue(sidebar.column.isFloating, "premise: the card is still dressed while it slides home")

        controller.window.setContentSize(controller.window.contentMinSize)

        XCTAssertFalse(sidebar.isDocked)
        XCTAssertFalse(sidebar.column.isFloating, "a yield that cancels the slide has to undress the card itself")
    }

    func test_focusSidebar_onAWindowTooNarrowToDock_floatsItAndTakesTheKeyboard() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        controller.window.setContentSize(controller.window.contentMinSize)
        try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface).focus()

        controller.handle(.focusSidebar)

        XCTAssertFalse(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(controller.sidebarForTesting.isRevealed)
        XCTAssertTrue(controller.window.firstResponder === controller.sidebarForTesting.view.rowsForTesting.first)
    }

    func test_focusSidebar_overAToolFloat_isBlockedLikePaneNav_andDoesNotDock() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))
        waitUntil(controller.floatsForTesting.isOpen, "the scratch float to open")
        let float = try XCTUnwrap(controller.floatsForTesting.shownSurface as? RecordingSurface)

        controller.handle(.focusSidebar)

        XCTAssertFalse(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(controller.window.firstResponder === float.view)
        let content = try XCTUnwrap(controller.window.contentView)
        XCTAssertTrue(
            descendants(of: content).contains {
                ($0 as? NSTextField)?.stringValue.hasSuffix("is open. Close it to get back to your panes.") == true
            }, "the float explains why, as it does for pane nav")
    }

    func test_ctrlCmdS_docking_leavesFocusInThePane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        try toggleSidebar(in: controller)

        XCTAssertTrue(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(controller.window.firstResponder === pane.view, "⌃⌘S shows the sidebar, it does not focus it")
    }

    func test_ctrlCmdS_collapsing_withTheSidebarFocused_returnsFocusToThePane() throws {
        Motion.isReduceMotionEnabled = { false }
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()
        controller.sidebarForTesting.focusActiveRow()

        try toggleSidebar(in: controller)

        XCTAssertFalse(controller.sidebarForTesting.isDocked)
        XCTAssertTrue(
            controller.window.firstResponder === pane.view, "focus returns as the slide starts, not when it lands")
    }

    func test_ctrlCmdS_collapsing_fromAPane_leavesFocusInThePane() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
        pane.focus()

        try toggleSidebar(in: controller)

        XCTAssertFalse(controller.sidebarForTesting.isDocked, "one press collapses from anywhere, as a drawer does")
        XCTAssertTrue(controller.window.firstResponder === pane.view)
    }

    private func toggleSidebar(in controller: WindowController) throws {
        try press("s", [.command, .control], keyCode: 1, in: controller)
    }

    private func showsToast(_ message: String, in controller: WindowController) -> Bool {
        guard let content = controller.window.contentView else { return false }
        return descendants(of: content).contains { ($0 as? NSTextField)?.stringValue == message }
    }

    private func interceptor(for controller: WindowController) -> KeyInterceptor {
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        controller.keyModeHost = keys
        interceptors.append(keys)
        return keys
    }

    private func nav(_ direction: Direction, in controller: WindowController) throws {
        let keys = interceptor(for: controller)
        XCTAssertNil(keys.route(navEvent(direction, [.command, .option], in: controller)), "⌘⌥ arrows are claimed")
    }

    private func navEvent(
        _ direction: Direction, _ modifiers: NSEvent.ModifierFlags, in controller: WindowController
    ) -> NSEvent {
        let (code, text): (UInt16, String) =
            switch direction {
            case .left: (123, "\u{F702}")
            case .right: (124, "\u{F703}")
            case .up: (126, "\u{F700}")
            case .down: (125, "\u{F701}")
            }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]),
            timestamp: 0, windowNumber: controller.window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }

    private enum Key {
        case up, down, `return`, escape

        var code: UInt16 {
            switch self {
            case .up: return 126
            case .down: return 125
            case .return: return 36
            case .escape: return 53
            }
        }

        var text: String {
            switch self {
            case .up: return "\u{F700}"
            case .down: return "\u{F701}"
            case .return: return "\r"
            case .escape: return "\u{1b}"
            }
        }

        var flags: NSEvent.ModifierFlags {
            switch self {
            case .up, .down: return [.function, .numericPad]
            case .return, .escape: return []
            }
        }
    }

    private func key(_ key: Key, in controller: WindowController) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: key.flags, timestamp: 0,
            windowNumber: controller.window.windowNumber, context: nil, characters: key.text,
            charactersIgnoringModifiers: key.text, isARepeat: false, keyCode: key.code)!
    }

    private func makeCrowdedController() -> WindowController {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        for n in 2...40 { _ = controller.addWorkspaceForTesting(name: "ws \(n)", folder: root) }
        controller.containerForTesting.layoutSubtreeIfNeeded()
        return controller
    }

    func test_moreRowsThanFit_theLastIsReachedByDownArrow() throws {
        let controller = makeCrowdedController()
        let view = controller.sidebarForTesting.view
        let rows = view.rowsForTesting

        view.focusRow(.workspace(controller.workspaceIDsForTesting[0]))
        for _ in 1..<rows.count { controller.window.sendEvent(key(.down, in: controller)) }

        XCTAssertTrue(controller.window.firstResponder === rows.last, "↓ walks to the last row")
    }

    func test_whileTheSidebarHoldsFocus_noPaneShowsTheFocusBorder() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.splitVertical)
        let pane = try XCTUnwrap(controller.focusedPanelForTesting)
        XCTAssertTrue(pane.isFocused, "precondition: the focused pane wears the focus border")

        controller.sidebarForTesting.focusActiveRow()
        XCTAssertFalse(pane.isFocused, "the focus border answers where the keyboard is")

        controller.window.sendEvent(key(.escape, in: controller))
        XCTAssertTrue(pane.isFocused, "and comes back with focus")
    }

    func test_whileTheWindowIsNotKey_noPaneShowsTheFocusBorder() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.splitVertical)
        let pane = try XCTUnwrap(controller.focusedPanelForTesting)
        XCTAssertTrue(pane.isFocused)

        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertFalse(pane.isFocused, "an unfocused window shows no focus border")

        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertTrue(pane.isFocused, "and it comes back when the window does")
    }

    func test_theWindowBecomingKeyAgain_leavesTheSidebarsFocusAlone() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        let pane = try XCTUnwrap(controller.focusedPanelForTesting)
        controller.sidebarForTesting.focusActiveRow()

        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))

        XCTAssertFalse(pane.isFocused, "the sidebar still holds focus, so the focus border stays out")
    }

    func test_aPickerOpenedFromTheSidebar_handsFocusBackToItsRow() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.sidebarForTesting.focusActiveRow()
        let row = try XCTUnwrap(controller.sidebarForTesting.view.rowsForTesting.first)
        XCTAssertTrue(controller.window.firstResponder === row, "precondition: the sidebar holds focus")

        controller.handle(.toggleRepoPicker)
        waitUntil(controller.isModalOverlayOpen, "the picker to open")
        controller.handle(.toggleRepoPicker)

        XCTAssertTrue(controller.window.firstResponder === row, "focus goes back where the picker was opened from")
    }

    func test_aConfirmRaisedFromACardOpenedInTheSidebar_handsFocusBackToItsRow() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.sidebarForTesting.focusActiveRow()
        let row = try XCTUnwrap(controller.sidebarForTesting.view.rowsForTesting.first)

        controller.handle(.toggleRepoPicker)
        waitUntil(controller.isModalOverlayOpen, "the picker to open")
        controller.presentConfirm(
            ConfirmPrompt(
                title: "Close Workspace", body: .message("This stops everything running in it."), confirmLabel: "Close"),
            onConfirm: {})
        controller.window.sendEvent(key(.escape, in: controller))

        XCTAssertFalse(controller.isConfirmOpen)
        XCTAssertTrue(
            controller.window.firstResponder === row,
            "the card closing is what returns focus, so the confirm has to read it after that")
    }

    func test_aConfirmCancelledFromTheSidebar_handsFocusBackToItsRow() throws {
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.sidebarForTesting.focusActiveRow()
        let row = try XCTUnwrap(controller.sidebarForTesting.view.rowsForTesting.first)

        controller.presentConfirm(
            ConfirmPrompt(
                title: "Close Workspace", body: .message("This stops everything running in it."), confirmLabel: "Close"),
            onConfirm: {})
        XCTAssertTrue(controller.isConfirmOpen)
        controller.window.sendEvent(key(.escape, in: controller))

        XCTAssertFalse(controller.isConfirmOpen)
        XCTAssertTrue(controller.window.firstResponder === row, "a cancelled confirm goes back to the row")
    }

    func test_leavingFillScreen_withTheSidebarDockedSince_keepsTheWindowAtItsMinimum() throws {
        Motion.isReduceMotionEnabled = { true }
        let controller = makeController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        XCTAssertFalse(controller.sidebarForTesting.isDocked, "precondition: collapsed, so the minimum is narrow")
        var narrow = controller.window.frame
        narrow.size.width = controller.window.contentMinSize.width
        controller.window.setFrame(narrow, display: true)

        controller.handle(.fillScreen)
        controller.handle(.toggleSidebar)
        let minimum = controller.window.contentMinSize.width
        controller.handle(.fillScreen)

        let restored = controller.window.contentRect(forFrameRect: controller.window.frame)
        XCTAssertGreaterThanOrEqual(
            restored.width, minimum - 0.5, "docking raised the minimum, so the restored frame follows it")
        if let visible = (controller.window.screen ?? NSScreen.main)?.visibleFrame {
            XCTAssertLessThanOrEqual(controller.window.frame.maxX, visible.maxX + 0.5, "and stays on screen")
        }
    }

    func test_theSidebarToggle_worksWithACardOpen_andLeavesItOpen() throws {
        let controller = makeController()
        controller.handle(.openSettings)
        let docked = controller.sidebarForTesting.isDocked

        controller.handle(.toggleSidebar)

        XCTAssertEqual(controller.sidebarForTesting.isDocked, !docked, "nothing blocks the sidebar toggle")
        XCTAssertTrue(controller.isModalOverlayOpen, "the card it was pressed over stays open")
    }

    // A folder whose HEAD file is real, so the sidebar sees it move, while git answers from the stand-in.
    private func fakeRepo(_ name: String) throws -> URL {
        let repo = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try GitFixture.write("ref: refs/heads/main\n", to: repo.appendingPathComponent(".git/HEAD"))
        git.repo(at: repo)
        return repo
    }

    private func branch(_ repo: URL) -> String? { GitRepoStatus.branch(repo, on: .thisMac) }

    private func switchBranch(of repo: URL, to branch: String) throws {
        git.repo(at: repo, branch: branch)
        try GitFixture.write("ref: refs/heads/\(branch)\n", to: repo.appendingPathComponent(".git/HEAD"))
    }

    func test_workspaceRow_showsNoBranch() throws {
        let repo = try fakeRepo("repo")
        let controller = makeController()
        let sidebar = controller.sidebarForTesting
        let id = controller.addWorkspaceForTesting(name: "repo", folder: repo)
        controller.activateWorkspaceForTesting(id)
        waitUntil(branch(repo) == "main" && sidebar.branchProbesInFlightForTesting.isEmpty, "the branch read to land")

        XCTAssertEqual(sidebar.view.rowsForTesting.last?.detailForTesting, "")
    }

    func test_row_followsABranchSwitchedWhileTheWindowStaysKey() throws {
        let repo = try fakeRepo("repo")
        let controller = makeController()
        let id = controller.addWorkspaceForTesting(name: "repo", folder: repo)
        controller.activateWorkspaceForTesting(id)
        waitUntil(branch(repo) == "main", "the first branch read to land")

        try switchBranch(of: repo, to: "other")
        clock.advance(by: WindowController.titlePollInterval)

        waitUntil(branch(repo) == "other", "the title poll's branch read to land")
    }

    func test_branchRefresh_rendersNothingWhenNoBranchMoved() throws {
        let repo = try fakeRepo("repo")
        let controller = makeController()
        let sidebar = controller.sidebarForTesting
        let id = controller.addWorkspaceForTesting(name: "repo", folder: repo)
        controller.activateWorkspaceForTesting(id)
        waitUntil(branch(repo) == "main", "the first branch read to land")
        waitUntil(sidebar.branchProbesInFlightForTesting.isEmpty, "every first probe to land")
        let renders = sidebar.view.rendersForTesting

        sidebar.refreshBranches()
        waitUntil(sidebar.branchProbesInFlightForTesting.isEmpty, "the refresh's probes to land")

        XCTAssertEqual(sidebar.view.rendersForTesting, renders, "an unchanged branch must not re-render the rows")
    }

    func test_branchRefresh_skipsOnlyAFolderStillInFlight() throws {
        let stuck = try fakeRepo("stuck")
        let live = try fakeRepo("live")
        let controller = makeController()
        let sidebar = controller.sidebarForTesting
        controller.activateWorkspaceForTesting(controller.addWorkspaceForTesting(name: "stuck", folder: stuck))
        controller.activateWorkspaceForTesting(controller.addWorkspaceForTesting(name: "live", folder: live))
        waitUntil(branch(stuck) == "main" && branch(live) == "main", "the first branch reads to land")
        waitUntil(sidebar.branchProbesInFlightForTesting.isEmpty, "every first probe to land")

        sidebar.holdBranchProbeForTesting(stuck)
        try switchBranch(of: stuck, to: "other")
        try switchBranch(of: live, to: "other")
        sidebar.refreshBranches()

        waitUntil(branch(live) == "other", "a hung folder must not stop the others refreshing")
        XCTAssertEqual(branch(stuck), "main", "a folder still in flight is not probed again")
        waitUntil(
            sidebar.branchProbesInFlightForTesting == [stuck.standardizedFileURL],
            "every probe but the hung folder's to land")
    }

    func test_aWindowsFirstRow_probesTheFolderItStartedIn() throws {
        let repo = try fakeRepo("repo")
        _ = makeController(initialCWD: repo)

        waitUntil(branch(repo) == "main", "the first workspace's branch to come from the folder its shell started in")
    }

    func test_slide_holdsAnOpenFloatsGridToo() throws {
        Motion.isReduceMotionEnabled = { false }
        let controller = makeController()
        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))
        waitUntil(controller.floatsForTesting.isOpen, "the scratch float to open")
        let floatSurface = try XCTUnwrap(controller.floatsForTesting.shownSurface as? RecordingSurface)

        controller.handle(.toggleSidebar)

        XCTAssertEqual(floatSurface.sizeSyncHolds, 1, "the float's edge moves with the canvas, so its grid is held")
        landings.land()
        XCTAssertEqual(floatSurface.sizeSyncHolds, 0, "the float's hold releases once the slide lands")
    }

    func test_slide_holdsThePaneGridUntilItLands() throws {
        Motion.isReduceMotionEnabled = { false }
        let controller = makeController()
        let paneSurface = try XCTUnwrap(surfaces.first)

        controller.handle(.toggleSidebar)

        XCTAssertEqual(paneSurface.sizeSyncHolds, 1, "the pane's grid is held while the sidebar slides")
        landings.land()
        XCTAssertEqual(paneSurface.sizeSyncHolds, 0, "the hold releases once the slide lands")
        XCTAssertTrue(controller.sidebarForTesting.view.isHidden, "the collapsed sidebar leaves once it lands")
    }

    func test_clickingARow_switchesToItsWorkspace_andFocusesItsPane() throws {
        let controller = makeController()
        let home = controller.activeWorkspaceIDForTesting
        let homeSurface = try XCTUnwrap(surfaces.first)
        let other = controller.addWorkspaceForTesting(name: "api", folder: root)
        let otherSurface = try XCTUnwrap(surfaces.last)
        controller.activateWorkspaceForTesting(home)
        let focusesBefore = otherSurface.focusCount
        controller.window.layoutIfNeeded()

        try click(controller.sidebarForTesting.view.rowsForTesting[1])

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, other)
        XCTAssertGreaterThan(otherSurface.focusCount, focusesBefore, "focus lands in the new workspace's pane")
        XCTAssertFalse(homeSurface.terminated, "the workspace left behind keeps running")

        try click(controller.sidebarForTesting.view.rowsForTesting[0])

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, home)
        XCTAssertTrue(try XCTUnwrap(surfaces.first) === homeSurface)
        XCTAssertEqual(homeSurface.startCount, 1, "the same process, not a restart")
    }

    func test_clickingTheActiveRow_keepsTheWorkspace_andReturnsFocusToItsPane() throws {
        let controller = makeController()
        let home = controller.activeWorkspaceIDForTesting
        let homeSurface = try XCTUnwrap(surfaces.first)
        _ = controller.addWorkspaceForTesting(name: "api", folder: root)
        controller.activateWorkspaceForTesting(home)
        let focusesBefore = homeSurface.focusCount

        try click(controller.sidebarForTesting.view.rowsForTesting[0])

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, home)
        XCTAssertGreaterThan(homeSurface.focusCount, focusesBefore, "a clicked row never keeps the keyboard")
    }

    func test_addButton_opensANewWorkspace() throws {
        let controller = makeController()
        let before = controller.workspaceIDsForTesting

        try click(controller.sidebarForTesting.view.addButtonForTesting)

        let added = controller.workspaceIDsForTesting.filter { !before.contains($0) }
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(controller.activeWorkspaceIDForTesting, added.first)
        XCTAssertTrue(modals(RepoPickerOverlay.self, in: controller).isEmpty)
    }

    func test_clickingAMachinesChevron_foldsItsSection_andRemembersIt() throws {
        let suite = "zenterm-sidebar-folds-\(UUID().uuidString)"
        let originalFolds = SidebarFolds.shared
        SidebarFolds.shared = SidebarFolds(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            SidebarFolds.shared = originalFolds
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let controller = makeController()
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        let here = try XCTUnwrap(controller.sidebarForTesting.view.sectionsForTesting.first)
        XCTAssertFalse(here.rows.isEmpty)

        try click(here.chevronForTesting)
        controller.window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(here.isFolded)
        let shown = here.rows.filter { !$0.isHidden }
        XCTAssertEqual(shown.count, 1, "the active workspace stays")
        XCTAssertEqual(here.clipHeightForTesting, try XCTUnwrap(shown.first).frame.height)
        XCTAssertTrue(SidebarFolds.shared.isFolded(SidebarFolds.thisMac))
    }

    func test_clickingAnAgentsMachineChevron_foldsItsAgents_andRemembersIt() throws {
        let suite = "zenterm-sidebar-agent-folds-\(UUID().uuidString)"
        let originalFolds = SidebarFolds.agents
        SidebarFolds.agents = SidebarFolds(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            SidebarFolds.agents = originalFolds
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let controller = makeController()
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        var item = SidebarAgentItem(
            id: SurfaceID(raw: 900), state: .working, summary: "on air", detail: "repo", message: nil)
        item.place = SidebarAgentItem.Place(name: "repo", order: 0, machine: "id-air")
        controller.sidebarForTesting.renderAgents([item])
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let air = try XCTUnwrap(controller.sidebarForTesting.view.agentMachineSectionsForTesting.last)
        XCTAssertEqual(air.machine, "id-air")

        try click(air.chevronForTesting)

        XCTAssertTrue(air.isFolded)
        XCTAssertTrue(SidebarFolds.agents.isFolded("id-air"))
    }

    func test_aFoldedChevron_restsTurned_afterLayoutMovesItMidSpin() throws {
        let suite = "zenterm-sidebar-folds-\(UUID().uuidString)"
        let originalFolds = SidebarFolds.shared
        SidebarFolds.shared = SidebarFolds(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            SidebarFolds.shared = originalFolds
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let controller = makeController()
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected)] }
        controller.machinesChanged()
        let here = try XCTUnwrap(controller.sidebarForTesting.view.sectionsForTesting.first)
        let chevron = here.chevronForTesting
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let restingFrame = chevron.frame
        Motion.isReduceMotionEnabled = { false }

        try click(chevron)
        chevron.setFrameOrigin(NSPoint(x: restingFrame.minX, y: restingFrame.minY + 1))
        controller.window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(here.isFolded)
        let layer = try XCTUnwrap(chevron.layer)
        let rest = CATransform3DConcat(layer.sublayerTransform, layer.transform)
        XCTAssertEqual(atan2(rest.m12, rest.m11), .pi / 2, accuracy: 0.001, "the glyph rests a quarter turn")
        let center = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        XCTAssertEqual(center.x * rest.m11 + center.y * rest.m21 + rest.m41, center.x, accuracy: 0.001)
        XCTAssertEqual(center.x * rest.m12 + center.y * rest.m22 + rest.m42, center.y, accuracy: 0.001)
    }

    func test_aMachinesAddButton_opensAWorkspaceOnIt_inItsHomeFolder() throws {
        let controller = makeController()
        let facts = MachineFacts(home: root.path, shell: ["/bin/sh"], integration: nil)
        controller.listMachines = { [Machine(id: "id-air", name: "air", state: .connected, facts: facts)] }
        controller.machinesChanged()
        let air = try XCTUnwrap(controller.sidebarForTesting.view.sectionsForTesting.last)

        try click(try XCTUnwrap(air.addButtonForTesting))

        let opened = try XCTUnwrap(controller.runningWorkspaces().last)
        XCTAssertEqual(opened.machine, "air")
        XCTAssertEqual(opened.folder.standardizedFileURL.path, root.standardizedFileURL.path)
        XCTAssertEqual(controller.activeWorkspaceIDForTesting, opened.id)
    }
}
