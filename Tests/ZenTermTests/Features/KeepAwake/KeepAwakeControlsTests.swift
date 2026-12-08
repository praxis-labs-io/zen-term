import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
struct KeepAwakeControlsTests {
    private final class Agents {
        var working = 0
    }

    private let power = FakePowerAssertions()
    private let battery = FakeBatterySource()
    private let clock = ManualClock()
    private let agents = Agents()
    private let keepAwake: KeepAwake
    private let controls: KeepAwakeControls

    init() {
        let agents = agents
        keepAwake = KeepAwake(
            power: power, battery: battery, clock: clock,
            settings: { KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60) },
            activeCount: { agents.working })
        controls = KeepAwakeControls(keepAwake: keepAwake)
    }

    @Test func theSwitch_startsAHoldUntilTurnedOff_withTheDisplayChosenWhileOff() {
        controls.chooseDisplay(1)
        #expect(!keepAwake.isOn, "choosing the display alone does not start a hold")

        #expect(controls.flip(true) == nil)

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

    @Test func aRefusedStart_returnsTheRefusal_andTheSwitchStaysOff() {
        battery.report(BatteryReading(isOnBattery: true, percent: 5))

        #expect(controls.flip(true) == .battery(percent: 5, stop: 10))
        #expect(!controls.isOn, "the switch shows on for a hold that never started")
    }

    @Test func choosingARow_startsThatHold_andChecksIt() {
        #expect(controls.rows.map(\.isCurrent) == [false, false, false, false, false])

        #expect(controls.choose(3) == nil)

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
        _ = controls.choose(row)
        #expect(keepAwake.hold?.until == .agentsFinish)
        #expect(controls.openingHighlight == nil, "on, the highlight goes")
    }

    @Test func paneHoldsAlone_turnTheSwitchOn_andTheSwitchEndsThemToo() {
        keepAwake.startPaneHold(SurfaceID(raw: 1), pane: 7, name: "build", for: nil)

        #expect(controls.isOn)
        #expect(controls.status(now: clock.now) == "Awake while the pane build holds it. The display can still sleep.")
        #expect(controls.rows.map(\.isCurrent) == [false, false, false, false, false], "no row of yours is on")

        #expect(controls.flip(false) == nil)

        #expect(!keepAwake.isOn, "the switch left a pane holding the Mac")
    }

    @Test func yourHold_withPaneHolds_namesThePanesAfterYourSentence() {
        #expect(controls.status(now: clock.now) == nil, "off has no status line")
        keepAwake.start(.turnedOff)
        keepAwake.startPaneHold(SurfaceID(raw: 1), pane: 7, name: "build", for: nil)
        keepAwake.startPaneHold(SurfaceID(raw: 2), pane: 8, name: "tests", for: nil)

        #expect(
            controls.status(now: clock.now)
                == "Awake until you turn it off. The display can still sleep. The panes build and tests hold it too.")
    }

    @Test func paneHoldsAlone_lightTheIndicator_withThePaneCount() {
        let footer = SidebarFooter(onPalette: {})
        var activity: IconButton.Activity?
        let menu = KeepAwakeMenu(
            keepAwake: keepAwake, indicator: footer.keepAwakeIndicator, clock: clock, onRefused: { _ in },
            onActivityChanged: { activity = $0 })
        defer { menu.shutdown() }

        keepAwake.startPaneHold(SurfaceID(raw: 1), pane: 7, name: "build", for: nil)

        #expect(footer.keepAwakeIndicator.awakeTextForTesting == "Awake")
        #expect(footer.keepAwakeIndicator.detailTextForTesting == "1 pane")
        #expect(!footer.keepAwakeIndicator.showsDisplayForTesting, "a pane hold never keeps the display on")
        #expect(activity == .live)
    }
}
