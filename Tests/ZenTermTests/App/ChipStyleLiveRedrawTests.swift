import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ChipStyleLiveRedrawTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-chip-style-redraw-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = tempRoot
        AppConfig.reload()
    }

    override func tearDown() {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        ConfigReset.toBuiltIn()
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func test_switchingTheStyle_redrawsAnOpenPaneHeaderChip() throws {
        // swiftlint:disable:next window_controller_in_tests - a config reload reaching an open pane header's chip through the window's own observer
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        self.controller = controller
        controller.mountAndStart()
        let header = try XCTUnwrap(descendants(of: controller.window.contentView!).first { $0 is PaneHeader })
        let chip = try XCTUnwrap(descendants(of: header).compactMap { $0 as? IconBadge }.first)
        XCTAssertEqual(chip.fillForTesting, Theme.current.chrome.chipRaised.nsColor.cgColor)

        try "chip-style = line-graphite\n".write(
            to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        drainMainQueue()

        XCTAssertEqual(chip.fillForTesting, ChromeThemeDeriver.graphiteChip.nsColor.cgColor)
    }
}
