import AppKit
import Sparkle
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
final class UpdateSimulatorSessionTests: XCTestCase {
    private let clock = ManualClock()
    private var simulator: UpdateSimulator!

    override func setUp() {
        super.setUp()
        simulator = UpdateSimulator(clock: clock) { _ in }
    }

    override func tearDown() {
        simulator.run(.clear)
        simulator = nil
        super.tearDown()
    }

    private var status: AppUpdate.Status? { simulator.appUpdate.status }

    private var isReady: Bool { if case .ready = status { true } else { false } }

    private func tick(_ count: Int) { clock.advance(by: UpdateSimulator.tickInterval * Double(count)) }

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
        tick(UpdateSimulator.ticksToReady)
        XCTAssertTrue(isReady, "the download to finish")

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
        drainMainQueue()
        tick(UpdateSimulator.ticksToReady)
        XCTAssertTrue(isReady, "the simulated download after Update")
    }

    func test_relaunchOnReady_clears() {
        simulator.run(.ready)
        simulator.flow.install()
        drainMainQueue()
        XCTAssertNil(status, "the simulated relaunch")
    }

    func test_skip_clearsTheOffer() {
        simulator.run(.offered)
        simulator.flow.skip()
        drainMainQueue()
        XCTAssertNil(status, "the skipped offer to clear")
    }

    func test_downloadingOverAQueuedUpdate_settlesOnReady_andStaysThere() {
        simulator.run(.offered)
        simulator.flow.install()

        simulator.run(.downloading)
        tick(UpdateSimulator.ticksToReady)
        XCTAssertTrue(isReady, "the download to finish")
        var changesAfterReady = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: simulator.appUpdate, queue: nil
        ) { _ in changesAfterReady += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        drainMainQueue()
        tick(10)

        XCTAssertEqual(changesAfterReady, 0, "no second download keeps ticking after ready")
    }

    func test_aStepQueuedUnderThePreviousPick_neverLandsOnTheNextOne() {
        simulator.run(.offered)
        simulator.flow.install()
        simulator.run(.clear)
        drainMainQueue()
        tick(UpdateSimulator.ticksToReady)

        XCTAssertNil(status, "the queued download was dropped")
    }

    func test_anUnknownLength_neverShowsAFraction() {
        simulator.run(.downloadingUnknownLength)
        tick(3)
        XCTAssertEqual(status, .downloading(UpdateSimulator.release, fraction: nil))
    }

    func test_preparing_isIndeterminateFirst_thenReady() {
        simulator.run(.preparing)
        tick(1)
        XCTAssertEqual(status, .preparing(UpdateSimulator.release, fraction: nil))
        tick(UpdateSimulator.ticksToReady)
        XCTAssertTrue(isReady)
    }

    private func retryAfterFailure(_ scenario: UpdateSimulator.Scenario) {
        simulator.run(scenario)
        drainMainQueue()
        XCTAssertEqual(status, .failed(UpdateSimulator.release), "premise: the failure outlives its session")
        simulator.flow.retry()
        XCTAssertEqual(status, .retrying(UpdateSimulator.release))
        tick(UpdateSimulator.ticksToCheck)
        drainMainQueue()
    }

    func test_retry_resumesTheDownload_throughToReady() {
        retryAfterFailure(.failed)
        XCTAssertEqual(status, .downloading(UpdateSimulator.release, fraction: 0))
        tick(UpdateSimulator.ticksToReady)
        XCTAssertEqual(status, .ready(UpdateSimulator.release))
    }

    func test_retry_findingANewerRelease_offersIt() {
        retryAfterFailure(.failedRetryFindsNewer)
        XCTAssertEqual(status, .available(UpdateSimulator.newerRelease))
    }

    func test_retry_findingNothing_clearsTheOffer() {
        retryAfterFailure(.failedRetryFindsNothing)
        XCTAssertEqual(status, .upToDate)
    }

    func test_retry_thatCannotCheck_canBeTriedAgain() {
        retryAfterFailure(.failedRetryCannotCheck)
        XCTAssertEqual(status, .failed(UpdateSimulator.release))
        simulator.flow.retry()
        XCTAssertEqual(status, .retrying(UpdateSimulator.release))
    }

    func test_clearDuringARetry_dropsIt() {
        simulator.run(.failed)
        drainMainQueue()
        simulator.flow.retry()
        simulator.run(.clear)
        tick(UpdateSimulator.ticksToReady)
        drainMainQueue()
        XCTAssertNil(status)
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
        drainMainQueue()
        XCTAssertTrue(isReady, "the refused quit leaves Relaunch on the card")

        simulator.flow.install()
        drainMainQueue()
        XCTAssertNil(status, "the retried quit to install")
    }

}
