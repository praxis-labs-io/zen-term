import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ScrollAndFindChordTests: WindowTestCase {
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
            .appendingPathComponent("zenterm-chords-\(UUID().uuidString)", isDirectory: true)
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

    private func makeWindow() -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root)
        controller.mountAndStart()
        controllers.append(controller)
        return controller
    }

    private func focusedSurface(_ controller: WindowController) throws -> RecordingSurface {
        try XCTUnwrap(controller.focusedSurfaceForTesting as? RecordingSurface)
    }

    func test_theFourScrollChordsMoveTheFocusedPanesViewport() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)

        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        let scrollKeys: [TypedKey] = [
            .chord("\u{F729}", [.command, .function], keyCode: 115),
            .chord("\u{F72B}", [.command, .function], keyCode: 119),
            .chord("\u{F72C}", [.command, .function], keyCode: 116),
            .chord("\u{F72D}", [.command, .function], keyCode: 121),
        ]
        for key in scrollKeys {
            XCTAssertNil(keys.route(try key.event(in: controller.window)))
        }

        XCTAssertEqual(surface.scrolls, [.top, .bottom, .pageFraction(-1), .pageFraction(1)])
    }

    func test_findSelectionOpensTheBarOnWhatIsSelected() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        surface.selectionText = "needle"

        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        let event = try TypedKey.chord("e", .command, keyCode: 14).event(in: controller.window)

        XCTAssertNil(keys.route(event))

        XCTAssertTrue(controller.search.isActive)
        XCTAssertEqual(surface.searches.last, "needle")
    }
}
