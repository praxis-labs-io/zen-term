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

    private func walk(
        _ controller: WindowController, _ chord: KeyInterceptor.ReservedChord, _ count: Int
    ) throws -> [ObjectIdentifier] {
        var stops: [ObjectIdentifier] = [try focused(controller)]
        for _ in 0..<count {
            controller.handle(chord)
            stops.append(try focused(controller))
        }
        return stops
    }

    func test_theNextAndPreviousPaneChords_walkTheRingInOppositeDirections() throws {
        let controller = makeWindow()
        threePanes(controller)

        let forward = try walk(controller, .nextPane, 3)
        let backward = try walk(controller, .prevPane, 3)

        XCTAssertEqual(Set(forward.dropLast()).count, 3, "three panes, three distinct stops: \(forward)")
        XCTAssertEqual(backward, forward.reversed())
    }
}
