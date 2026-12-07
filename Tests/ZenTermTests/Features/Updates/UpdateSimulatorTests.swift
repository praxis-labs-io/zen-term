import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class UpdateSimulatorTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalTick: TimeInterval = 0
    private var controllers: [WindowController] = []
    private var toasts: [String] = []
    private var simulator: UpdateSimulator!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        Motion.isReduceMotionEnabled = { true }
        originalTick = UpdateSimulator.tickInterval
        UpdateSimulator.tickInterval = 0.005
        simulator = UpdateSimulator { [unowned self] in toasts.append($0.title) }
    }

    override func tearDownWithError() throws {
        simulator.run(.clear)
        simulator = nil
        for controller in controllers { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controllers = []
        UpdateSimulator.tickInterval = originalTick
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let wc = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        wc.updateFlow = simulator.flow
        controllers.append(wc)
        return wc
    }

    private var status: AppUpdate.Status? { simulator.appUpdate.status }

    private func cardTitle(in wc: WindowController) -> String? { wc.sidebarColumn.updateCard?.titleForTesting }

    func test_theOfferVariants_carryTheirReleases() {
        let wc = makeWindow()
        simulator.run(.offeredCritical)
        XCTAssertEqual(status?.release?.isCritical, true)
        XCTAssertEqual(wc.sidebarForTesting.updateButtonForTesting.activityDotForTesting.state, .warning)

        simulator.run(.offeredNoBullets)
        XCTAssertEqual(status?.release?.notes, [])
    }

    func test_ready_isAnAlreadyDownloadedOffer() {
        let wc = makeWindow()
        simulator.run(.ready)
        XCTAssertEqual(cardTitle(in: wc), "9.9.9 Is Ready")
    }

    func test_upToDateAndCouldNotCheck_announceTheirToasts_andShowNoCard() {
        let wc = makeWindow()

        simulator.run(.upToDate)
        simulator.run(.couldNotCheck)

        XCTAssertEqual(toasts, [ZenUpdateDriver.upToDateNotice.title, ZenUpdateDriver.checkFailedNotice.title])
        XCTAssertNil(wc.sidebarColumn.updateCard)
    }

    func test_clear_removesTheCard() {
        let wc = makeWindow()
        simulator.run(.downloading)
        simulator.run(.clear)
        XCTAssertNil(status)
        XCTAssertNil(wc.sidebarColumn.updateCard)
    }
}
