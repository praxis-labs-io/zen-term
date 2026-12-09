import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneCycleTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(GeneralConfig.builtIn)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-pane-cycle-\(UUID().uuidString)", isDirectory: true)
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

    /// Lays out between splits: `split` refuses a pane whose bounds are still zero.
    private func threePanes(_ controller: WindowController) {
        controller.handle(.splitVertical)
        controller.window.contentView?.layoutSubtreeIfNeeded()
        controller.handle(.splitHorizontal)
        controller.window.contentView?.layoutSubtreeIfNeeded()
    }

    private func makeWindow() -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: root)
        controller.mountAndStart()
        controllers.append(controller)
        return controller
    }

    private func focused(_ controller: WindowController) throws -> ObjectIdentifier {
        ObjectIdentifier(try XCTUnwrap(controller.focusedPanelForTesting))
    }

    private func keyDown(for action: KeyInterceptor.ReservedChord, in window: NSWindow) throws -> NSEvent {
        let chord = try XCTUnwrap(
            Chord.displayed(action, in: GeneralConfig.current.keymap), "no shortcut for \(action)")
        let typed = try XCTUnwrap(KeyboardLayout.resolve(chord), "this layout cannot type \(chord.configToken)")
        var flags: NSEvent.ModifierFlags = []
        if chord.command { flags.insert(.command) }
        if chord.shift { flags.insert(.shift) }
        if chord.option { flags.insert(.option) }
        if chord.control { flags.insert(.control) }
        return try TypedKey.chord(typed.text ?? chord.key, flags, keyCode: typed.keyCode).event(in: window)
    }

    private func walk(
        _ controller: WindowController, through keys: KeyInterceptor, _ action: KeyInterceptor.ReservedChord,
        _ count: Int
    ) throws -> [ObjectIdentifier] {
        let event = try keyDown(for: action, in: controller.window)
        var stops: [ObjectIdentifier] = [try focused(controller)]
        for _ in 0..<count {
            XCTAssertNil(keys.route(event), "the chrome did not claim the \(action) shortcut")
            stops.append(try focused(controller))
        }
        return stops
    }

    func test_theNextAndPreviousPaneShortcuts_walkTheRingInOppositeDirections() throws {
        let controller = makeWindow()
        threePanes(controller)
        let delegate = AppDelegate()
        let keys = delegate.wireKeysForTesting(to: controller)

        let forward = try walk(controller, through: keys, .nextPane, 3)
        let backward = try walk(controller, through: keys, .prevPane, 3)
        withExtendedLifetime(delegate) {}

        XCTAssertEqual(Set(forward.dropLast()).count, 3, "three panes, three distinct stops: \(forward)")
        XCTAssertEqual(backward, forward.reversed())
    }
}
