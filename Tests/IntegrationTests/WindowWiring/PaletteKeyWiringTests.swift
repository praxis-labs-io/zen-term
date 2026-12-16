import AppKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaletteKeyWiringTests: WindowTestCase {
    private var window: NSWindow?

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
                toggle: Chord(command: true, control: true, key: "p"))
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
        var passedOn = 0
        let probe = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { passedOn += 1 }
            return event
        }
        defer { probe.map(NSEvent.removeMonitor) }
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        keys.passThroughGuard = { [weak window = controller.window] in
            controller.passesThrough($0, as: $1, firstResponder: window?.firstResponder)
        }
        controller.handle(.toggleCommandPalette)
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
        XCTAssertEqual(passedOn, 0, "the menu takes the Escape, so it never reaches the palette")
        XCTAssertTrue(controller.modal?.overlay === palette)

        NSApp.sendEvent(escape)
        XCTAssertEqual(passedOn, 1, "with the menu gone, the next Escape goes on to the palette")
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

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
