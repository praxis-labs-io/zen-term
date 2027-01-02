import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class KeepAwakeTests: XCTestCase {
    private var power: FakePowerAssertions!
    private var battery: FakeBatterySource!
    private var clock: ManualClock!
    private var settings = KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60)
    private var working = 0
    private var releases: [KeepAwake.Release] = []
    private var keepAwake: KeepAwake!

    override func setUp() {
        super.setUp()
        power = FakePowerAssertions()
        battery = FakeBatterySource()
        clock = ManualClock()
        settings = KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60)
        working = 0
        releases = []
        makeKeepAwake()
    }

    private func makeKeepAwake() {
        keepAwake = KeepAwake(
            power: power, battery: battery, clock: clock, settings: { [unowned self] in self.settings },
            activeCount: { [unowned self] in self.working })
        keepAwake.onRelease = { [unowned self] in self.releases.append($0) }
    }

    func test_keepAwake_holdsTheMacOnly_untilTurnedOff_withNoRelease() {
        XCTAssertNil(keepAwake.start(.turnedOff))

        XCTAssertEqual(keepAwake.hold?.until, .turnedOff)
        XCTAssertEqual(power.held, false, "the display can still sleep")

        clock.advance(by: 24 * 60 * 60)
        XCTAssertTrue(keepAwake.isOn)

        keepAwake.turnOff()
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertNil(power.held)
        XCTAssertEqual(releases, [], "a release you trigger has no toast")
    }

    func test_displayChoice_startsFromTheSetting_andIsRememberedAcrossHolds() {
        settings.keepsDisplayOn = true
        makeKeepAwake()
        keepAwake.start()
        XCTAssertEqual(power.held, true)
        keepAwake.turnOff()

        keepAwake.start(keepsDisplayOn: false)
        keepAwake.turnOff()
        keepAwake.start()

        XCTAssertEqual(power.held, false, "the choice made in the app outlives the hold")
        XCTAssertFalse(keepAwake.keepsDisplayOn)
    }

    func test_turningTheDisplayOn_whileOn_keepsTheEndCondition() {
        keepAwake.start(.duration(30 * 60))
        let endsAt = keepAwake.hold?.endsAt
        clock.advance(by: 10 * 60)

        keepAwake.start(keepsDisplayOn: true)

        XCTAssertEqual(power.held, true)
        XCTAssertEqual(keepAwake.hold?.until, .duration(30 * 60))
        XCTAssertEqual(keepAwake.hold?.endsAt, endsAt)
        clock.advance(by: 20 * 60)
        XCTAssertEqual(releases, [.timeUp(30 * 60)])
    }

    func test_untilAgentsFinish_withNothingWorking_doesNotStart() {
        XCTAssertEqual(keepAwake.start(.agentsFinish), .nothingWorking)
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertNil(power.held)
    }

    func test_untilAgentsFinish_releasesAfterTheGrace_onceTheCountFallsToZero() {
        working = 2
        keepAwake.start(.agentsFinish)
        working = 1
        keepAwake.activityChanged()
        XCTAssertNil(keepAwake.hold?.graceEndsAt, "one agent is still working")

        working = 0
        keepAwake.activityChanged()
        XCTAssertEqual(keepAwake.hold?.graceEndsAt, clock.now.addingTimeInterval(60))

        clock.advance(by: 59)
        XCTAssertTrue(keepAwake.isOn)
        clock.advance(by: 1)
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertNil(power.held)
        XCTAssertEqual(releases, [.agentsFinished])
    }

    func test_workStartingDuringTheGrace_carriesTheHoldOn() {
        working = 1
        keepAwake.start(.agentsFinish)
        working = 0
        keepAwake.activityChanged()
        clock.advance(by: 30)

        working = 1
        keepAwake.activityChanged()
        XCTAssertNil(keepAwake.hold?.graceEndsAt)
        clock.advance(by: 60)
        XCTAssertTrue(keepAwake.isOn, "the first grace no longer ends it")

        working = 0
        keepAwake.activityChanged()
        clock.advance(by: 60)
        XCTAssertEqual(releases, [.agentsFinished], "a fresh grace runs after the second finish")
    }

    func test_aZeroGrace_releasesAsTheLastAgentFinishes() {
        settings.grace = 0
        working = 1
        keepAwake.start(.agentsFinish)
        working = 0
        keepAwake.activityChanged()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(releases, [.agentsFinished])
    }

    func test_aTimedHold_releasesWhenItsTimeRunsOut() {
        keepAwake.start(.duration(60 * 60))
        XCTAssertEqual(keepAwake.hold?.endsAt, clock.now.addingTimeInterval(60 * 60))

        clock.advance(by: 60 * 60 - 1)
        XCTAssertTrue(keepAwake.isOn)
        clock.advance(by: 1)

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(releases, [.timeUp(60 * 60)])
    }

    func test_waking_pastATimedHoldsEnd_releasesAtOnce() {
        keepAwake.start(.duration(60 * 60))
        clock.advance(by: 30 * 60)

        clock.sleep(for: 8 * 60 * 60)
        keepAwake.didWake()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(releases, [.timeUp(60 * 60)])
    }

    func test_waking_beforeATimedHoldsEnd_endsItOnTheWallClock() {
        keepAwake.start(.duration(60 * 60))
        clock.advance(by: 10 * 60)
        clock.sleep(for: 20 * 60)
        keepAwake.didWake()

        clock.advance(by: 30 * 60 - 1)
        XCTAssertTrue(keepAwake.isOn)
        clock.advance(by: 1)
        XCTAssertEqual(releases, [.timeUp(60 * 60)], "the nap counts toward the hour")
    }

    func test_waking_pastTheGrace_releasesAtOnce() {
        working = 1
        keepAwake.start(.agentsFinish)
        working = 0
        keepAwake.activityChanged()

        clock.sleep(for: 10 * 60)
        keepAwake.didWake()

        XCTAssertEqual(releases, [.agentsFinished])
    }

    func test_startingAnotherEndCondition_replacesTheTimer() {
        working = 1
        keepAwake.start(.duration(30 * 60))
        keepAwake.start(.agentsFinish)

        clock.advance(by: 2 * 60 * 60)

        XCTAssertEqual(keepAwake.hold?.until, .agentsFinish)
        XCTAssertEqual(releases, [])
    }

    func test_activityChanges_doNotEndAHoldThatIsNotWaitingOnAgents() {
        keepAwake.start(.turnedOff)
        keepAwake.activityChanged()
        clock.advance(by: 120)

        XCTAssertTrue(keepAwake.isOn)
    }

    func test_batteryFallingBelowTheStop_releasesEveryHold() {
        keepAwake.start(.turnedOff)
        battery.report(BatteryReading(isOnBattery: true, percent: 10))
        XCTAssertTrue(keepAwake.isOn, "at the stop is not below it")

        battery.report(BatteryReading(isOnBattery: true, percent: 9))

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertNil(power.held)
        XCTAssertEqual(releases, [.battery(percent: 9)])
    }

    func test_batteryStop_appliesOnlyOnBattery_andNeverMeansNever() {
        keepAwake.start(.turnedOff)
        battery.report(BatteryReading(isOnBattery: false, percent: 4))
        XCTAssertTrue(keepAwake.isOn, "on power the hold carries on")

        settings.batteryStop = nil
        battery.report(BatteryReading(isOnBattery: true, percent: 4))
        XCTAssertTrue(keepAwake.isOn)
        XCTAssertEqual(releases, [])
    }

    func test_startingBelowTheStop_onBattery_doesNotStart() {
        battery.reading = BatteryReading(isOnBattery: true, percent: 8)

        XCTAssertEqual(keepAwake.start(.duration(60 * 60)), .battery(percent: 8, stop: 10))
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertNil(power.held)
    }

    func test_raisingTheStopAboveTheCharge_releasesOnSettingsChange() {
        battery.reading = BatteryReading(isOnBattery: true, percent: 15)
        keepAwake.start(.turnedOff)

        settings.batteryStop = 20
        keepAwake.settingsChanged()

        XCTAssertEqual(releases, [.battery(percent: 15)])
    }

    func test_changingTheDisplaySetting_whileOn_reassertsTheHold() {
        keepAwake.start(.turnedOff)

        settings.keepsDisplayOn = true
        keepAwake.settingsChanged()

        XCTAssertEqual(power.held, true)
        XCTAssertTrue(keepAwake.keepsDisplayOn)
    }

    func test_aChangeInTheAgentCount_isAnnounced_onlyWhenTheCountMoves() {
        var announcements = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .keepAwakeDidChange, object: keepAwake, queue: nil
        ) { _ in announcements += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        working = 3
        keepAwake.activityChanged()
        keepAwake.activityChanged()
        working = 2
        keepAwake.activityChanged()

        XCTAssertEqual(announcements, 2, "each new count is announced once, a repeat is not")
    }

    func test_aDisplayChoiceMadeWhileOff_isUsedByTheNextStart() {
        keepAwake.setKeepsDisplayOn(true)
        XCTAssertNil(power.held, "choosing the display alone does not hold")

        keepAwake.start(.turnedOff)

        XCTAssertEqual(power.held, true)
    }

    func test_aDisplayChoiceMadeWhileOn_reassertsTheHold_andKeepsTheEndCondition() {
        keepAwake.start(.duration(60 * 60))

        keepAwake.setKeepsDisplayOn(true)

        XCTAssertEqual(power.held, true)
        XCTAssertEqual(keepAwake.hold?.until, .duration(60 * 60))
    }

    func test_aRefusedMac_startsNoHold_andKeepsTheDisplayChoice() {
        power.refusesMac = true

        XCTAssertEqual(keepAwake.start(.duration(60 * 60), keepsDisplayOn: true), .system)

        XCTAssertNil(keepAwake.hold)
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertFalse(keepAwake.holdsDisplay)
        XCTAssertFalse(keepAwake.keepsDisplayOn, "a start that never happened changed the choice")
        clock.advance(by: 60 * 60)
        XCTAssertEqual(releases, [], "a timer ran for a hold that never started")
    }

    func test_aRefusedDisplay_keepsTheMacAwake_andClaimsNoDisplay() {
        power.refusesDisplay = true

        XCTAssertEqual(keepAwake.start(.turnedOff, keepsDisplayOn: true), .display)

        XCTAssertEqual(keepAwake.hold?.until, .turnedOff)
        XCTAssertEqual(power.held, false)
        XCTAssertFalse(keepAwake.holdsDisplay)
    }

    func test_aDisplayRefusedDuringAHold_keepsTheHold_andCanBeAskedForAgain() {
        keepAwake.start(.duration(60 * 60))
        power.refusesDisplay = true

        XCTAssertEqual(keepAwake.setKeepsDisplayOn(true), .display)
        XCTAssertEqual(keepAwake.hold?.until, .duration(60 * 60))
        XCTAssertFalse(keepAwake.holdsDisplay)

        power.refusesDisplay = false
        XCTAssertNil(keepAwake.setKeepsDisplayOn(true))
        XCTAssertTrue(keepAwake.holdsDisplay)
        keepAwake.turnOff()
        XCTAssertFalse(keepAwake.holdsDisplay)
    }

    func test_theDisplaySetting_refusedDuringAHold_isReported() {
        keepAwake.start(.turnedOff)
        power.refusesDisplay = true
        settings.keepsDisplayOn = true

        XCTAssertEqual(keepAwake.settingsChanged(), .display)

        XCTAssertTrue(keepAwake.isOn)
        XCTAssertFalse(keepAwake.holdsDisplay)
    }

    func test_everyChange_isAnnounced() {
        let announced = expectation(forNotification: .keepAwakeDidChange, object: keepAwake)
        announced.expectedFulfillmentCount = 2

        keepAwake.start(.turnedOff)
        keepAwake.turnOff()

        wait(for: [announced], timeout: 1)
    }

    func test_paneHolds_countThisMacsAndEachOtherMachinesApart() {
        keepAwake.paneHoldsChanged(["t1", "t4", "air/t2", "work/t9", "air/t3"])

        XCTAssertEqual(keepAwake.paneHolds.here, 2)
        XCTAssertEqual(
            keepAwake.paneHolds.machines, [.init(name: "air", count: 2), .init(name: "work", count: 1)])
    }

    func test_thisMacsPaneHolds_turnItOn_withoutAssertingForIt() {
        settings.keepsDisplayOn = true
        makeKeepAwake()

        keepAwake.paneHoldsChanged(["t1"])

        XCTAssertTrue(keepAwake.isOn)
        XCTAssertNil(keepAwake.hold, "the person's hold is not started")
        XCTAssertNil(power.held, "the server asserts for its panes")
    }

    func test_anotherMachinesPaneHolds_leaveThisMacOff() {
        keepAwake.paneHoldsChanged(["air/t2"])

        XCTAssertFalse(keepAwake.isOn)
    }

    func test_turnOff_endsThePersonsHoldAndThisMacsPaneHolds_andLeavesOtherMachinesAlone() {
        var ended: [String?] = []
        keepAwake.endPaneHolds = {
            ended.append($0)
            $1(true)
        }
        keepAwake.start(.turnedOff)
        keepAwake.paneHoldsChanged(["t1", "air/t2"])

        keepAwake.turnOff()

        XCTAssertNil(keepAwake.hold)
        XCTAssertNil(power.held)
        XCTAssertEqual(ended, [nil])
        XCTAssertFalse(keepAwake.isOn, "the switch waited on the server's event")
        XCTAssertEqual(keepAwake.paneHolds.machines, [.init(name: "air", count: 1)])
        XCTAssertEqual(releases, [])
    }

    func test_anEndTheServerFailed_showsItsHoldsAgain() {
        var answer: ((Bool) -> Void)?
        keepAwake.endPaneHolds = { answer = $1 }
        keepAwake.paneHoldsChanged(["t1"])
        keepAwake.turnOff()
        XCTAssertFalse(keepAwake.isOn)

        answer?(false)

        XCTAssertTrue(keepAwake.isOn)
    }

    func test_anEndingsHolds_stayHidden_asTheServerDropsThemOneAtATime() {
        keepAwake.endPaneHolds = { _, _ in }
        keepAwake.paneHoldsChanged(["t1", "t2", "air/t3", "air/t4"])

        keepAwake.turnOff()
        keepAwake.endHolds(on: "air")
        keepAwake.paneHoldsChanged(["t2", "air/t4"])

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(keepAwake.paneHolds.machines, [])
        keepAwake.paneHoldsChanged(["t2", "air/t4", "t9"])
        XCTAssertEqual(keepAwake.paneHolds.here, 1, "a hold started after the end shows")
    }

    func test_turnOff_asksThisMacsServer_beforeAnyHoldReachesTheApp_andNeverAnotherMachines() {
        var ended: [String?] = []
        keepAwake.endPaneHolds = {
            ended.append($0)
            $1(true)
        }
        keepAwake.paneHoldsChanged(["air/t2"])

        keepAwake.turnOff()

        XCTAssertEqual(ended, [nil])
    }

    func test_endHoldsOnAMachine_endsOnlyThatMachines() {
        var ended: [String?] = []
        keepAwake.endPaneHolds = {
            ended.append($0)
            $1(true)
        }
        keepAwake.start(.turnedOff)
        keepAwake.paneHoldsChanged(["t1", "air/t2"])

        keepAwake.endHolds(on: "air")

        XCTAssertEqual(ended, ["air"])
        XCTAssertEqual(keepAwake.paneHolds.machines, [])
        XCTAssertEqual(keepAwake.paneHolds.here, 1)
        XCTAssertNotNil(keepAwake.hold)
    }

    func test_theBatteryStop_endsThePersonsHoldAndThisMacsPaneHolds_withOneToast() {
        var ended: [String?] = []
        keepAwake.endPaneHolds = {
            ended.append($0)
            $1(true)
        }
        keepAwake.start(.turnedOff)
        keepAwake.paneHoldsChanged(["t1", "air/t2"])

        battery.report(BatteryReading(isOnBattery: true, percent: 9))
        battery.report(BatteryReading(isOnBattery: true, percent: 8))

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(ended, [nil])
        XCTAssertEqual(releases, [.battery(percent: 9)])
    }

    func test_theBatteryStop_endsAPaneHoldThatArrivesLate_andItsToastWaitsForTheServer() {
        var answer: ((Bool) -> Void)?
        keepAwake.endPaneHolds = { _, done in answer = done }
        battery.report(BatteryReading(isOnBattery: true, percent: 9))

        keepAwake.paneHoldsChanged(["t1"])

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(releases, [])
        answer?(true)
        XCTAssertEqual(releases, [.battery(percent: 9)])
    }

    func test_aFailedEnd_leavesHidden_theHoldsAnotherEndStillCovers() {
        var answers: [(Bool) -> Void] = []
        keepAwake.endPaneHolds = { answers.append($1) }
        keepAwake.paneHoldsChanged(["t1"])
        keepAwake.turnOff()
        keepAwake.paneHoldsChanged(["t1", "t2"])
        keepAwake.turnOff()

        answers[0](false)

        XCTAssertFalse(keepAwake.isOn)
        answers[1](false)
        XCTAssertEqual(keepAwake.paneHolds.here, 2)
    }

    func test_theBatteryStop_toastsOnce_forHoldsThatArriveOneByOne_andNotAfterANewHold() {
        var answers: [(Bool) -> Void] = []
        keepAwake.endPaneHolds = { answers.append($1) }
        battery.report(BatteryReading(isOnBattery: true, percent: 9))

        keepAwake.paneHoldsChanged(["t1"])
        keepAwake.paneHoldsChanged(["t1", "t2"])
        for answer in answers { answer(true) }

        XCTAssertEqual(answers.count, 2)
        XCTAssertEqual(releases, [.battery(percent: 9)])
        keepAwake.paneHoldsChanged(["t1", "t2", "t3"])
        XCTAssertEqual(answers.count, 3)
        battery.report(BatteryReading(isOnBattery: false, percent: 9))
        keepAwake.start(.turnedOff)
        answers[2](true)
        XCTAssertEqual(releases, [.battery(percent: 9)], "the stop toasted over a hold started after it")
    }

    func test_theBatteryStop_withOnlyPaneHoldsHere_endsThemWithItsToast() {
        var ended: [String?] = []
        keepAwake.endPaneHolds = {
            ended.append($0)
            $1(true)
        }
        keepAwake.paneHoldsChanged(["t1"])

        battery.report(BatteryReading(isOnBattery: true, percent: 9))

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(ended, [nil])
        XCTAssertEqual(releases, [.battery(percent: 9)])
    }

    func test_anUnchangedSetOfHolds_announcesNothing() {
        keepAwake.paneHoldsChanged(["t1"])
        let announced = expectation(forNotification: .keepAwakeDidChange, object: keepAwake)
        announced.isInverted = true

        keepAwake.paneHoldsChanged(["t1"])

        wait(for: [announced], timeout: 0.1)
    }
}
