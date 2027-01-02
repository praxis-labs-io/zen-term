import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
final class KeepAwakeMenuTests {
    private let footer = SidebarFooter(onPalette: {})
    private let power = FakePowerAssertions()
    private let battery = FakeBatterySource()
    private let awakeClock = ManualClock()
    private var working = 0
    private var activity: IconButton.Activity?
    private var keepAwake: KeepAwake!
    private var menu: KeepAwakeMenu!

    init() {
        let settings = KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60)
        keepAwake = KeepAwake(
            power: power, battery: battery, clock: awakeClock, settings: { settings },
            activeCount: { [unowned self] in self.working })
        menu = KeepAwakeMenu(
            keepAwake: keepAwake, indicator: footer.keepAwakeIndicator, clock: awakeClock,
            onRefused: { _ in },
            onActivityChanged: { [unowned self] in self.activity = $0 })
    }

    isolated deinit {
        menu.shutdown()
    }

    private var indicator: KeepAwakeIndicator { footer.keepAwakeIndicator }

    @Test func theIndicatorsSpokenValue_includesTheBatteryWarning() {
        keepAwake.start(.turnedOff)
        battery.report(BatteryReading(isOnBattery: true, percent: 20))

        #expect(indicator.accessibilityValue() as? String == "Awake, battery low")
    }

    @Test func theIndicator_showsEachState() {
        #expect(indicator.awakeTextForTesting == nil, "off is a bare cup")

        keepAwake.start(.turnedOff)
        #expect(indicator.awakeTextForTesting == "Awake")
        #expect(indicator.detailTextForTesting == nil)
        #expect(!indicator.showsDisplayForTesting)

        working = 3
        keepAwake.start(.agentsFinish, keepsDisplayOn: true)
        #expect(indicator.detailTextForTesting == "3 agents")
        #expect(indicator.showsDisplayForTesting)

        working = 2
        keepAwake.activityChanged()
        #expect(indicator.detailTextForTesting == "2 agents", "the count did not follow the agents")

        working = 0
        keepAwake.activityChanged()
        #expect(indicator.detailTextForTesting == "ending in 60s")
        awakeClock.advance(by: 15)
        #expect(indicator.detailTextForTesting == "ending in 45s", "the grace did not count down")
    }

    @Test func aTimedHold_ticksByTheMinute_thenBySecond() {
        keepAwake.start(.duration(30 * 60))
        #expect(indicator.detailTextForTesting == "30m")

        awakeClock.advance(by: 60)
        #expect(indicator.detailTextForTesting == "29m")

        awakeClock.advance(by: 27 * 60)
        #expect(indicator.detailTextForTesting == "2m")
        awakeClock.advance(by: 60)
        #expect(indicator.detailTextForTesting == "1m", "the last minute skipped 1m")
        awakeClock.advance(by: 1)
        #expect(indicator.detailTextForTesting == "59s")
    }

    @Test func nearTheBatteryStop_theDotTurnsWarning() {
        keepAwake.start(.turnedOff)
        #expect(activity == .live)

        battery.report(BatteryReading(isOnBattery: true, percent: 20))

        #expect(activity == .warning)

        keepAwake.turnOff()
        #expect(activity == nil, "the dot stayed after the hold ended")
    }
}
