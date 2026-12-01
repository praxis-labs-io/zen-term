import AppKit
import TerminalKit
import XCTest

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

    private var isReady: Bool { if case .ready = status { true } else { false } }

    private func cardTitle(in wc: WindowController) -> String? { wc.sidebarColumn.updateCard?.titleForTesting }

    func test_anOffer_reachesTheCardInEveryWindow() {
        let first = makeWindow()
        let second = makeWindow()

        simulator.run(.offered)

        XCTAssertEqual(status, .available(UpdateSimulator.release))
        XCTAssertEqual(cardTitle(in: first), "ZenTerm 9.9.9")
        XCTAssertEqual(cardTitle(in: second), "ZenTerm 9.9.9")
        XCTAssertFalse(first.sidebarForTesting.updateButtonForTesting.activityDotHiddenForTesting)
    }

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

    func test_downloading_ticksUpToReady() {
        var fractions: [Double] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: simulator.appUpdate, queue: nil
        ) { [unowned self] _ in
            MainActor.assumeIsolated {
                if case .downloading(_, let fraction?) = status { fractions.append(fraction) }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        simulator.run(.downloading)
        XCTAssertEqual(status?.release, UpdateSimulator.release)
        waitUntil(isReady, "the download to finish")

        XCTAssertGreaterThan(fractions.count, 2)
        XCTAssertEqual(fractions, fractions.sorted(), "the fraction only climbs")
        XCTAssertEqual(status?.release, UpdateSimulator.release)
    }

    func test_downloadingWithNoRelease_knowsNoRelease() {
        simulator.run(.offered)
        simulator.run(.downloadingNoRelease)
        guard case .downloading(nil, _) = status else { return XCTFail("expected a download with no release") }
    }

    func test_updateOnAnOffer_downloadsThenReadies() {
        simulator.run(.offered)
        simulator.flow.install()
        waitUntil(isReady, "the simulated download after Update")
    }

    func test_relaunchOnReady_clears() {
        simulator.run(.ready)
        simulator.flow.relaunch()
        waitUntil(status == nil, "the simulated relaunch")
    }

    func test_later_endsTheSession_andHoldsTheOffer() {
        simulator.run(.offered)
        simulator.flow.later()
        waitUntil(!simulator.appUpdate.isInFlight, "the session to end")
        XCTAssertEqual(status, .available(UpdateSimulator.release))
    }

    func test_skip_clearsTheOffer() {
        simulator.run(.offered)
        simulator.flow.skip()
        waitUntil(status == nil, "the skipped offer to clear")
    }

    func test_checking_holdsUntilTheNextOffer_thenInstallsIt() {
        let wc = makeWindow()
        simulator.run(.checking)
        waitUntil(simulator.flow.isChecking, "Checking")
        XCTAssertEqual(UpdateCardView.State(simulator.flow), .checking(UpdateSimulator.release))
        XCTAssertNotNil(wc.sidebarColumn.updateCard)

        simulator.run(.offered)

        XCTAssertFalse(simulator.flow.isChecking)
        waitUntil(isReady, "the carried Update to download")
    }

    private func spin(_ seconds: TimeInterval, mode: RunLoop.Mode = .default) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.current.run(mode: mode, before: Date().addingTimeInterval(0.01)) }
    }

    private var fraction: Double? {
        if case .downloading(_, let fraction) = status { fraction } else { nil }
    }

    func test_downloadingFromChecking_settlesOnReady_andStaysThere() {
        simulator.run(.checking)
        waitUntil(simulator.flow.isChecking, "Checking")

        simulator.run(.downloading)
        waitUntil(isReady, "the download to finish")
        var changesAfterReady = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: simulator.appUpdate, queue: nil
        ) { _ in changesAfterReady += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        spin(UpdateSimulator.tickInterval * 10)

        XCTAssertEqual(changesAfterReady, 0, "no second download keeps ticking after ready")
    }

    func test_aStepQueuedUnderThePreviousPick_neverLandsOnTheNextOne() {
        simulator.run(.checking)
        simulator.run(.clear)
        spin(0.05)

        XCTAssertFalse(simulator.flow.isChecking, "Checking's queued Update was dropped")
        XCTAssertNil(status)
    }

    func test_theDownload_keepsTickingWhileAMenuIsOpen() throws {
        simulator.run(.downloading)
        spin(UpdateSimulator.tickInterval * 2)
        let before = try XCTUnwrap(fraction)

        spin(UpdateSimulator.tickInterval * 4, mode: .eventTracking)

        XCTAssertGreaterThan(fraction ?? 1, before, "a menu tracks the mouse in the event-tracking mode")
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

    func test_theDebugMenu_listsEveryState_forTheAppDelegate() throws {
        MainMenu.install()
        let debug = try XCTUnwrap(NSApp.mainMenu?.items.first { $0.submenu?.title == "Debug" }?.submenu)
        let simulatorMenu = try XCTUnwrap(debug.item(withTitle: "Update Simulator")?.submenu)

        XCTAssertEqual(simulatorMenu.items.map(\.title), UpdateSimulator.Scenario.allCases.map(\.title))
        XCTAssertEqual(simulatorMenu.items.map(\.tag), UpdateSimulator.Scenario.allCases.map(\.rawValue))
        for item in simulatorMenu.items {
            XCTAssertEqual(item.action, #selector(AppDelegate.simulateUpdate(_:)))
        }
        XCTAssertTrue(AppDelegate.instancesRespond(to: #selector(AppDelegate.simulateUpdate(_:))))
    }
}
