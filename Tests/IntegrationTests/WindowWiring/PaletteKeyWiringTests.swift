import AppKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaletteKeyWiringTests: WindowTestCase {
    private var window: NSWindow?
    private var clicks = 0

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    func test_commandPalette_escDismisses() throws {
        var dismissed = false
        let overlay = CommandPaletteOverlay(commands: { [] }, onRun: { _ in }, onDismiss: { dismissed = true })
        let window = try mount(overlay)
        let esc = try TypedKey.escape.event(in: window)

        XCTAssertTrue(try XCTUnwrap(window.contentView).performKeyEquivalent(with: esc), "the card root must claim Esc")

        XCTAssertTrue(dismissed)
    }

    func test_repoPicker_shiftReturnInTheSearchField_opensTheWorkspace() throws {
        var chosen: [String] = []
        let overlay = RepoPickerOverlay(
            entries: [
                Workspace(title: "alpha", path: URL(fileURLWithPath: "/zenterm-key-wiring/alpha"), tabs: [], env: [:])
            ],
            onChoose: { workspace, _ in chosen.append(workspace.title) }, onAddWorkspace: {},
            onNewWorkspace: { _ in }, onDismiss: {})
        let window = try mount(overlay)
        select("alpha", in: overlay)
        let shiftReturn = try TypedKey.chord("\r", .shift, keyCode: 36).event(in: window)
        NSApp.postEvent(shiftReturn, atStart: true)
        let dequeued = try XCTUnwrap(
            NSApp.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true))

        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the search field's editor has focus")
        editor.keyDown(with: dequeued)

        XCTAssertEqual(chosen, ["alpha"])
    }

    func test_commandK_throughTheKeyInterceptor_opensTheActionsMenu_andEscapeClosesOnlyTheMenu() throws {
        let originalConfig = GeneralConfig.current
        let originalOverride = TerminalSurfaceFactory.makeOverride
        var config = GeneralConfig.builtIn
        config.floats = [
            ToolFloat(
                id: "probe", order: 1, title: "Probe", icon: "hammer", command: "true", dir: nil,
                widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
                toggle: KeyChord(command: true, control: true, key: "p"))
        ]
        GeneralConfig.setCurrentForTesting(config)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            initialCWD: FileManager.default.temporaryDirectory)
        defer {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            TerminalSurfaceFactory.makeOverride = originalOverride
            GeneralConfig.setCurrentForTesting(originalConfig)
        }
        controller.mountAndStart()
        let keys = KeyInterceptor()
        keys.setKeymap(DefaultShortcuts.map)
        keys.onKeyAction = { controller.handle($0) }
        keys.passThroughGuard = { [weak window = controller.window] in
            controller.passesThrough($0, as: $1, firstResponder: window?.firstResponder)
        }
        controller.handle(.command(.toggleCommandPalette))
        let palette = try XCTUnwrap(controller.modal?.overlay as? CommandPaletteOverlay)
        let editor = try XCTUnwrap(controller.window.firstResponder as? NSTextView)
        editor.insertText("Probe", replacementRange: NSRange(location: NSNotFound, length: 0))
        let commandK = try TypedKey.chord("k", .command, keyCode: 40).event(in: controller.window)

        let routed = try XCTUnwrap(keys.route(commandK), "the open palette owns the chord, not Clear Screen")
        XCTAssertTrue(controller.window.performKeyEquivalent(with: routed))
        XCTAssertTrue(palette.isActionsMenuOpen)
        XCTAssertTrue(controller.window.firstResponder === editor, "the search field keeps the keyboard")

        let escape = try TypedKey.escape.event(in: controller.window)
        NSApp.sendEvent(escape)
        XCTAssertFalse(palette.isActionsMenuOpen)
        XCTAssertTrue(controller.modal?.overlay === palette)

        XCTAssertTrue(try XCTUnwrap(controller.window.contentView).performKeyEquivalent(with: escape))
        XCTAssertNil(controller.modal, "with the menu gone, the next Escape closes the palette")
    }

    func test_worktreesThatLoadUnderAnOpenActionsMenu_joinIt_andKeepItsHighlight() throws {
        let repo = URL(fileURLWithPath: "/zenterm-key-wiring/alpha")
        let overlay = RepoPickerOverlay(
            entries: [Workspace(title: "alpha", path: repo, tabs: [], env: [:])],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let window = try mount(overlay)
        select("alpha", in: overlay)
        let commandK = try TypedKey.chord("k", .command, keyCode: 40).event(in: window)
        XCTAssertTrue(overlay.performKeyEquivalent(with: commandK))
        let press = { (selector: Selector) in
            _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: selector)
        }
        press(#selector(NSResponder.moveDown(_:)))

        let worktree = Worktree(
            path: URL(fileURLWithPath: "/zenterm-key-wiring/one"), branch: "one", head: "0000000", isLocked: false)
        overlay.setWorktrees(
            WorktreeListing(commonDir: repo.appendingPathComponent(".git"), worktrees: [worktree]), for: repo)

        XCTAssertTrue(overlay.isActionsMenuOpen)
        let folded = overlay.numberOfRows()
        press(#selector(NSResponder.moveUp(_:)))
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(overlay.numberOfRows(), folded + 1, "Show Worktrees sits above New Worktree…, still highlighted")
    }

    func test_anOpenWorktreeGitStopsListing_closesItsActionsMenu() throws {
        let repo = URL(fileURLWithPath: "/zenterm-key-wiring/alpha")
        let worktree = Worktree(
            path: URL(fileURLWithPath: "/zenterm-key-wiring/one"), branch: "one", head: "0000000", isLocked: false)
        let commonDir = repo.appendingPathComponent(".git")
        let overlay = RepoPickerOverlay(
            entries: [Workspace(title: "alpha", path: repo, tabs: [], env: [:])],
            open: [
                RunningWorkspace(
                    window: 1, id: WorkspaceID(raw: 1), name: "alpha: one", folder: worktree.path, isWorktree: true,
                    removedWorktreeName: nil)
            ],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let window = try mount(overlay)
        overlay.setWorktrees(WorktreeListing(commonDir: commonDir, worktrees: [worktree]), for: repo)
        select("alpha: one", in: overlay)
        let commandK = try TypedKey.chord("k", .command, keyCode: 40).event(in: window)
        XCTAssertTrue(overlay.performKeyEquivalent(with: commandK))
        XCTAssertTrue(overlay.isActionsMenuOpen, "premise: the listed worktree has actions")

        overlay.setWorktrees(WorktreeListing(commonDir: commonDir, worktrees: []), for: repo)

        XCTAssertEqual(overlay.barHintsForTesting.map(\.label), ["Switch"])
        XCTAssertFalse(overlay.isActionsMenuOpen)
    }

    func test_commandK_underAConfirm_leavesTheActionsMenuShut() throws {
        let overlay = RepoPickerOverlay(
            entries: [
                Workspace(title: "alpha", path: URL(fileURLWithPath: "/zenterm-key-wiring/alpha"), tabs: [], env: [:])
            ],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let window = try mount(overlay)
        select("alpha", in: overlay)
        let commandK = try TypedKey.chord("k", .command, keyCode: 40).event(in: window)
        XCTAssertTrue(overlay.performKeyEquivalent(with: commandK))
        XCTAssertTrue(overlay.isActionsMenuOpen, "premise: the selected workspace has actions")
        XCTAssertTrue(overlay.performKeyEquivalent(with: commandK))
        XCTAssertFalse(overlay.isActionsMenuOpen)

        overlay.presentConfirm(.unsavedChanges) {}

        XCTAssertTrue(overlay.performKeyEquivalent(with: commandK), "the panel still claims the chord")
        XCTAssertFalse(overlay.isActionsMenuOpen)
    }

    func test_aRightClickOnARow_opensThatRowsMenuAtThePointer_andARefreshKeepsItThere() throws {
        let alpha = URL(fileURLWithPath: "/zenterm-key-wiring/alpha")
        let beta = URL(fileURLWithPath: "/zenterm-key-wiring/beta")
        var edited: [String] = []
        let overlay = RepoPickerOverlay(
            entries: [
                Workspace(title: "alpha", path: alpha, tabs: [], env: [:]),
                Workspace(title: "beta", path: beta, tabs: [], env: [:]),
            ],
            onChoose: { workspace, _ in XCTFail("chose \(workspace.title)") }, onAddWorkspace: {},
            onEdit: { edited.append($0.title) }, onDismiss: {})
        let window = try mount(overlay)
        let selectedTitle = { (overlay.rowViews[overlay.selected] as? ListRow)?.title }
        let press = { (selector: Selector) in
            _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: selector)
        }

        try click(.rightMouseDown, on: row("alpha", in: overlay), in: window)
        XCTAssertTrue(overlay.isActionsMenuOpen)
        XCTAssertEqual(selectedTitle(), "alpha")

        let point = try click(.leftMouseDown, .control, on: row("beta", in: overlay), in: window)
        XCTAssertTrue(overlay.isActionsMenuOpen)
        XCTAssertEqual(selectedTitle(), "beta")
        XCTAssertEqual(try menuCorner(in: window), point)

        let worktree = Worktree(
            path: URL(fileURLWithPath: "/zenterm-key-wiring/one"), branch: "one", head: "0000000", isLocked: false)
        overlay.setWorktrees(
            WorktreeListing(commonDir: beta.appendingPathComponent(".git"), worktrees: [worktree]), for: beta)
        XCTAssertEqual(try menuCorner(in: window), point, "the menu that gained Show Worktrees stays at the pointer")

        press(#selector(NSResponder.moveUp(_:)))
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(edited, ["beta"], "Edit Workspace… is the last item of the clicked row's menu")
    }

    func test_clicksThatOpenNoMenu_andTheActionsHintThatTogglesIt() throws {
        let runOnly = PaletteCommand(title: "Add Machine…", shortcut: "", category: .app, action: .addMachine)
        let commands = [CommandCatalog.spec(for: .command(.newTab)), runOnly]
        for isSample in [true, false] {
            let overlay = CommandPaletteOverlay(
                commands: { commands }, onRun: { _ in XCTFail("ran a command") }, presentsSample: isSample,
                onDismiss: {})
            let window = try mount(overlay)
            for view in overlay.rowViews where isSample || (view as? ListRow)?.title != commands[0].title {
                try click(.rightMouseDown, on: view, in: window)
                try click(.leftMouseDown, .control, on: view, in: window)
                XCTAssertFalse(overlay.isActionsMenuOpen, "\(view)")
            }
            guard !isSample else { continue }

            try click(.rightMouseDown, on: row(commands[0].title, in: overlay), in: window)
            XCTAssertTrue(overlay.isActionsMenuOpen, "premise: New Tab has more than Run")
            overlay.closeActionsMenu()
            let hint = try XCTUnwrap(
                descendants(of: overlay.footer).compactMap { $0 as? HintFooter.Item }.last, "Actions is the last hint")
            try click(.leftMouseDown, on: hint, in: window)
            XCTAssertTrue(overlay.isActionsMenuOpen)
            try click(.leftMouseDown, on: hint, in: window)
            XCTAssertFalse(overlay.isActionsMenuOpen, "the click that shuts the menu does not open it again")
            try click(.leftMouseDown, on: hint, in: window)
            XCTAssertTrue(overlay.isActionsMenuOpen)
        }
    }

    // Dequeued like a real press, so `NSApp.currentEvent` and the popover's event monitor both see it.
    // AppKit gives a window that is not on screen no mouse events, so the hit view gets the press here.
    @discardableResult
    private func click(
        _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [], on view: NSView, in window: NSWindow
    ) throws -> NSPoint {
        window.contentView?.layoutSubtreeIfNeeded()
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        clicks += 1
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: clicks, clickCount: 1, pressure: 1))
        NSApp.postEvent(event, atStart: true)
        let dequeued = try XCTUnwrap(
            NSApp.nextEvent(
                matching: NSEvent.EventTypeMask(type: type), until: .distantPast, inMode: .default, dequeue: true))
        NSApp.sendEvent(dequeued)
        let hit = try XCTUnwrap(window.contentView?.hitTest(point))
        type == .rightMouseDown ? hit.rightMouseDown(with: dequeued) : hit.mouseDown(with: dequeued)
        return point
    }

    private func row(_ title: String, in overlay: PaletteOverlay) throws -> NSView {
        try XCTUnwrap(overlay.rowViews.first { ($0 as? ListRow)?.title == title })
    }

    private func menuCorner(in window: NSWindow) throws -> NSPoint {
        let card = try XCTUnwrap(
            window.contentView?.subviews.last { $0 is ShadowCardView })
        return card.convert(NSPoint(x: card.bounds.minX, y: card.bounds.maxY), to: nil)
    }

    private func mount(_ overlay: PaletteOverlay) throws -> NSWindow {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        self.window = window
        let field = try XCTUnwrap(
            descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
        XCTAssertTrue(window.makeFirstResponder(field))
        return window
    }

    private func select(_ title: String, in overlay: RepoPickerOverlay) {
        for _ in 0..<overlay.numberOfRows() where (overlay.rowViews[overlay.selected] as? ListRow)?.title != title {
            _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
