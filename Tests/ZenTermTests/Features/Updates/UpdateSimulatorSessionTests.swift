import AppKit
import Sparkle
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class UpdateSimulatorSessionTests: XCTestCase {
    private var originalTick: TimeInterval = 0
    private var simulator: UpdateSimulator!

    override func setUp() {
        super.setUp()
        originalTick = UpdateSimulator.tickInterval
        UpdateSimulator.tickInterval = 0.005
        simulator = UpdateSimulator { _ in }
    }

    override func tearDown() {
        simulator.run(.clear)
        simulator = nil
        UpdateSimulator.tickInterval = originalTick
        super.tearDown()
    }

    private var status: AppUpdate.Status? { simulator.appUpdate.status }

    private var isReady: Bool { if case .ready = status { true } else { false } }

    func test_downloading_ticksUpToReady() {
        var fractions: [Double] = []
        let appUpdate = simulator.appUpdate
        let observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: appUpdate, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                if case .downloading(_, let fraction?) = appUpdate.status { fractions.append(fraction) }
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
        simulator.flow.install()
        waitUntil(status == nil, "the simulated relaunch")
    }

    func test_later_clearsTheOffer_andEndsTheSession() {
        simulator.run(.offered)
        simulator.flow.later()
        XCTAssertNil(status)
        waitUntil(!simulator.appUpdate.isInFlight, "the session to end")
    }

    func test_skip_clearsTheOffer() {
        simulator.run(.offered)
        simulator.flow.skip()
        waitUntil(status == nil, "the skipped offer to clear")
    }

    private func spin(_ seconds: TimeInterval, mode: RunLoop.Mode = .default) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.current.run(mode: mode, before: Date().addingTimeInterval(0.01)) }
    }

    private var fraction: Double? {
        if case .downloading(_, let fraction) = status { fraction } else { nil }
    }

    func test_downloadingOverAQueuedUpdate_settlesOnReady_andStaysThere() {
        simulator.run(.offered)
        simulator.flow.install()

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
        simulator.run(.offered)
        simulator.flow.install()
        simulator.run(.clear)
        spin(0.05)

        XCTAssertNil(status, "the queued download was dropped")
    }

    func test_theDownload_keepsTickingWhileAMenuIsOpen() throws {
        simulator.run(.downloading)
        spin(UpdateSimulator.tickInterval * 2)
        let before = try XCTUnwrap(fraction)

        spin(UpdateSimulator.tickInterval * 4, mode: .eventTracking)

        XCTAssertGreaterThan(fraction ?? 1, before, "a menu tracks the mouse in the event-tracking mode")
    }

    func test_theDebugMenu_listsEveryState_forTheAppDelegate() throws {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }
        MainMenu.install()
        let debug = try XCTUnwrap(app.mainMenu?.items.first { $0.submenu?.title == "Debug" }?.submenu)
        let simulatorMenu = try XCTUnwrap(debug.item(withTitle: "Update Simulator")?.submenu)

        XCTAssertEqual(simulatorMenu.items.map(\.title), UpdateSimulator.Scenario.allCases.map(\.title))
        XCTAssertEqual(simulatorMenu.items.map(\.tag), UpdateSimulator.Scenario.allCases.map(\.rawValue))
        for item in simulatorMenu.items {
            XCTAssertEqual(item.action, #selector(AppDelegate.simulateUpdate(_:)))
        }
        XCTAssertTrue(AppDelegate.instancesRespond(to: #selector(AppDelegate.simulateUpdate(_:))))
    }

    func test_relaunchOnAQuitRefusal_keepsTheCard_andRelaunchAgainInstalls() {
        simulator.run(.readyQuitRefused)
        simulator.flow.install()
        spin(0.05)
        XCTAssertTrue(isReady, "the refused quit leaves Relaunch on the card")

        simulator.flow.install()
        waitUntil(status == nil, "the retried quit to install")
    }

    func test_laterOnAQuitRefusal_hidesTheCard() {
        simulator.run(.readyQuitRefused)
        simulator.flow.install()
        spin(0.05)

        simulator.flow.later()

        XCTAssertNil(status)
    }
}
