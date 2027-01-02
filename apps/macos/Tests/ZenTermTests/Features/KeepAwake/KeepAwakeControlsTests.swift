import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct KeepAwakeControlsTests {
    private final class Agents {
        var working = 0
    }

    private final class Refusals {
        var seen: [KeepAwake.Refusal] = []
    }

    private let power = FakePowerAssertions()
    private let battery = FakeBatterySource()
    private let clock = ManualClock()
    private let agents = Agents()
    private let refusals = Refusals()
    private let keepAwake: KeepAwake
    private let controls: KeepAwakeControls

    init() {
        let agents = agents
        keepAwake = KeepAwake(
            power: power, battery: battery, clock: clock,
            settings: { KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60) },
            activeCount: { agents.working })
        let refusals = refusals
        controls = KeepAwakeControls(keepAwake: keepAwake, onRefused: { refusals.seen.append($0) })
    }

    @Test func theSwitch_startsAHoldUntilTurnedOff_withTheDisplayChosenWhileOff() {
        controls.chooseDisplay(1)
        #expect(!keepAwake.isOn, "choosing the display alone does not start a hold")

        controls.flip(true)

        #expect(refusals.seen.isEmpty)
        #expect(keepAwake.hold?.until == .turnedOff)
        #expect(power.held == true, "the display chosen while off was not used")
        #expect(controls.isOn)
    }

    @Test func aDisplayChoiceMadeWhileOff_isWhatTheControlsShow_andAStartFromElsewhereHonorsIt() {
        #expect(controls.displaySelection == 0)

        controls.chooseDisplay(1)

        #expect(controls.displaySelection == 1)
        keepAwake.start(.turnedOff)
        #expect(power.held == true)
    }

    @Test func choosingTheDisplay_whileOn_keepsTheEndCondition() {
        agents.working = 2
        keepAwake.start(.agentsFinish)

        controls.chooseDisplay(1)

        #expect(keepAwake.hold?.until == .agentsFinish)
        #expect(power.held == true)
    }

    @Test func aRefusedStart_goesToTheToast_andTheSwitchStaysOff() {
        battery.report(BatteryReading(isOnBattery: true, percent: 5))

        controls.flip(true)
        controls.choose(0)

        #expect(refusals.seen == [.battery(percent: 5, stop: 10), .battery(percent: 5, stop: 10)])
        #expect(!controls.isOn, "the switch shows on for a hold that never started")
    }

    @Test func aMacRefusal_goesToTheToast_andTheSwitchStaysOff() {
        power.refusesMac = true

        controls.flip(true)
        controls.choose(3)

        #expect(refusals.seen == [.system, .system])
        #expect(!controls.isOn)
        #expect(controls.status(now: clock.now) == nil)
        #expect(controls.rows.allSatisfy { !$0.isCurrent })
    }

    @Test func aDisplayRefusal_goesToTheToast_andTheControlsShowTheMacAlone() {
        controls.flip(true)
        power.refusesDisplay = true

        controls.chooseDisplay(1)

        #expect(refusals.seen == [.display])
        #expect(controls.isOn)
        #expect(controls.displaySelection == 0, "the control claims a display macOS refused")
        #expect(controls.status(now: clock.now) == "Awake until you turn it off. The display can sleep.")

        controls.chooseDisplay(0)
        power.refusesDisplay = false
        controls.choose(3)

        #expect(!keepAwake.holdsDisplay, "choosing This Mac after a refusal was not kept")
    }

    @Test func choosingARow_startsThatHold_andChecksIt() {
        #expect(controls.rows.map(\.isCurrent) == [false, false, false, false, false])

        controls.choose(3)

        #expect(keepAwake.hold?.until == .duration(60 * 60))
        #expect(controls.rows.map(\.isCurrent) == [false, false, false, true, false])
    }

    @Test func offWithAgentsWorking_highlightsUntilAgentsFinish_andShowsTheCount() throws {
        #expect(controls.openingHighlight == nil, "no agents, no highlight")
        #expect(controls.rows[KeepAwakeControls.agentsRow].isEnabled == false)

        agents.working = 3
        keepAwake.activityChanged()

        let row = try #require(controls.openingHighlight)
        #expect(row == KeepAwakeControls.agentsRow)
        #expect(controls.rows[row].note == "3 working")
        #expect(controls.rows[row].isEnabled)
        controls.choose(row)
        #expect(keepAwake.hold?.until == .agentsFinish)
        #expect(controls.openingHighlight == nil, "on, the highlight goes")
    }

    @Test func paneHoldsAlone_turnTheSwitchOn_andTheSwitchEndsThemToo() {
        keepAwake.paneHoldsChanged(["t1"])

        #expect(controls.isOn)
        #expect(controls.status(now: clock.now) == "Awake while 1 pane holds it. The display can sleep.")
        #expect(controls.rows.map(\.isCurrent) == [false, false, false, false, false], "no row of yours is on")

        controls.flip(false)

        #expect(!keepAwake.isOn, "the switch left a pane holding the Mac")
    }

    @Test func yourHold_withPaneHolds_countsThisMacsAfterYourSentence() {
        #expect(controls.status(now: clock.now) == nil, "off has no status line")
        keepAwake.start(.turnedOff)
        keepAwake.paneHoldsChanged(["t1", "t2", "air/t3"])

        #expect(
            controls.status(now: clock.now)
                == "Awake until you turn it off. The display can sleep. 2 panes hold it too.")
    }
}
