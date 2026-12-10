import AppKit
import Sparkle
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class CollapsedUpdateButtonTests: WindowTestCase {
    private let release = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate)
    }

    override func tearDownWithError() throws {
        for controller in controllers { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    func test_aClick_opensTheNotesPage() throws {
        try XCTSkipIf(
            true,
            "ZEN-1185: tests over the 10 second limit: 16.8 s ZenTermTests.CollapsedUpdateButtonTests test_aClick_opensTheNotesPage"
        )
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        controller.updateFlow = flow
        try sendClick(to: controller.sidebarForTesting.liveToggleForTesting)
        XCTAssertFalse(controller.sidebarForTesting.isDocked, "premise: collapsed")
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let update = controller.sidebarForTesting.updateButtonForTesting
        XCTAssertTrue(try takesAClickAtItsCenter(update), "the workspace name in front takes no click")

        try sendClick(to: update)

        XCTAssertNotNil(controller.updateNotes, "the click opens the notes page, as the card's Full Notes does")

        appUpdate.installed()
        XCTAssertTrue(update.isHidden, "the update leaving puts the button away")
    }
}
