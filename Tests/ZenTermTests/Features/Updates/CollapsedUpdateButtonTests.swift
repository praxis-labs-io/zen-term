import AppKit
import Sparkle
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class CollapsedUpdateButtonTests: WindowTestCase {
    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place"], notesURL: nil, isCritical: false)
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        Motion.isReduceMotionEnabled = { true }
        SidebarController.resetLastChoiceForTesting()
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate)
    }

    override func tearDownWithError() throws {
        for controller in controllers { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        SidebarController.resetLastChoiceForTesting()
        try super.tearDownWithError()
    }

    private func makeCollapsedWindow() throws -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        controller.updateFlow = flow
        try sendClick(to: controller.sidebarForTesting.liveToggleForTesting)
        XCTAssertFalse(controller.sidebarForTesting.isDocked, "premise: collapsed")
        return controller
    }

    private func frame(of view: NSView, in controller: WindowController) -> NSRect {
        controller.containerForTesting.layoutSubtreeIfNeeded()
        return view.convert(view.bounds, to: controller.containerForTesting)
    }

    private func button(in controller: WindowController) -> IconButton {
        controller.sidebarForTesting.updateButtonForTesting
    }

    func test_theButton_showsOnlyWhileAnUpdateIsOffered() throws {
        let wc = try makeCollapsedWindow()
        XCTAssertTrue(button(in: wc).isHidden, "no update, no button")

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        XCTAssertFalse(button(in: wc).isHidden)

        appUpdate.downloading(fraction: 0.4)
        XCTAssertFalse(button(in: wc).isHidden, "downloading keeps it")

        appUpdate.ready(reply: { _ in })
        XCTAssertFalse(button(in: wc).isHidden, "ready keeps it")

        appUpdate.installed()
        XCTAssertTrue(button(in: wc).isHidden)
    }

    func test_later_putsTheButtonAway() throws {
        let wc = try makeCollapsedWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        flow.later()

        XCTAssertTrue(button(in: wc).isHidden, "Later clears the update, so the button goes with it")
    }

    func test_upToDate_showsNoButton() throws {
        let wc = try makeCollapsedWindow()
        appUpdate.notFound(userInitiated: true)
        XCTAssertTrue(button(in: wc).isHidden)
    }

    func test_theButton_hidesWhileTheSidebarIsDocked() throws {
        let wc = try makeCollapsedWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        try sendClick(to: wc.sidebarForTesting.liveToggleForTesting)

        XCTAssertTrue(wc.sidebarForTesting.isDocked, "premise: docked")
        XCTAssertTrue(button(in: wc).isHidden, "docked, the card in the sidebar carries the update")
    }

    func test_theButton_sitsBesideTheToggle_andTheNameClearsIt() throws {
        let wc = try makeCollapsedWindow()
        let sidebar = wc.sidebarForTesting
        let toggle = frame(of: sidebar.windowToggleForTesting, in: wc)
        let nameBefore = frame(of: sidebar.lead.workspaceNameLabelForTesting, in: wc)

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        let update = frame(of: button(in: wc), in: wc)
        XCTAssertEqual(update.minX, toggle.maxX + SidebarFooter.spacing)
        XCTAssertEqual(update.midY, toggle.midY)
        let name = frame(of: sidebar.lead.workspaceNameLabelForTesting, in: wc)
        XCTAssertGreaterThan(name.minX, update.maxX, "the workspace name moves right to clear the button")

        appUpdate.installed()

        XCTAssertEqual(
            frame(of: sidebar.lead.workspaceNameLabelForTesting, in: wc).minX, nameBefore.minX,
            "and moves back when the button leaves")
    }

    func test_aClick_opensTheNotesPage() throws {
        let wc = try makeCollapsedWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let update = button(in: wc)
        XCTAssertTrue(try takesAClickAtItsCenter(update), "the workspace name in front takes no click")

        try sendClick(to: update)

        XCTAssertNotNil(wc.updateNotes, "the click opens the notes page, as the card's Full Notes does")
    }

    func test_theTooltip_isTheCardsTitle() throws {
        let wc = try makeCollapsedWindow()

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        XCTAssertEqual(button(in: wc).tooltipLabelForTesting, "ZenTerm 9.9.9")
        XCTAssertEqual(button(in: wc).accessibilityLabel(), "ZenTerm 9.9.9")

        appUpdate.installed()
        appUpdate.found(release, stage: .downloaded, reply: { _ in })
        XCTAssertEqual(button(in: wc).tooltipLabelForTesting, "9.9.9 Is Ready")
        XCTAssertEqual(button(in: wc).tooltipLabelForTesting, wc.sidebarColumn.updateCard?.titleForTesting)
    }

    func test_theDot_isAccent_orWarningForASecurityUpdate() throws {
        let wc = try makeCollapsedWindow()

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        XCTAssertEqual(button(in: wc).activityDotForTesting.state, .live)

        XCTAssertNil(button(in: wc).accessibilityValue() as? String)

        appUpdate.installed()
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)
        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })
        XCTAssertEqual(button(in: wc).activityDotForTesting.state, .warning)
        XCTAssertEqual(button(in: wc).accessibilityValue() as? String, "Security update")
        appUpdate.downloading(fraction: 0.4)
        XCTAssertEqual(button(in: wc).activityDotForTesting.state, .warning, "a critical download stays critical")

        appUpdate.installed()
        appUpdate.found(critical, stage: .downloaded, reply: { _ in })
        XCTAssertEqual(
            button(in: wc).activityDotForTesting.state, .live, "ready takes the card's accent, critical or not")
    }
}
