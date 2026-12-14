import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct KeepAwakeMenuIndicatorTests {
    private final class Activity {
        var latest: IconButton.Activity?
    }

    private let clock = ManualClock()
    private let footer = SidebarFooter(onPalette: {})
    private let activity = Activity()
    private let keepAwake: KeepAwake
    private let menu: KeepAwakeMenu

    init() {
        keepAwake = KeepAwake(
            power: FakePowerAssertions(), battery: FakeBatterySource(), clock: clock,
            settings: { KeepAwake.Settings(keepsDisplayOn: false, batteryStop: 10, grace: 60) },
            activeCount: { 0 })
        let activity = activity
        menu = KeepAwakeMenu(
            keepAwake: keepAwake, indicator: footer.keepAwakeIndicator, clock: clock, onRefused: { _ in },
            onActivityChanged: { activity.latest = $0 })
    }

    private var indicator: KeepAwakeIndicator { footer.keepAwakeIndicator }

    @Test func paneHoldsAlone_lightTheIndicator_withThePaneCount_untilTheyEnd() {
        defer { menu.shutdown() }

        keepAwake.paneHoldsChanged(["t1", "air/t2"])

        #expect(indicator.awakeTextForTesting == "Awake")
        #expect(indicator.detailTextForTesting == "1 pane")
        #expect(!indicator.showsDisplayForTesting, "a pane hold never keeps the display on")
        #expect(activity.latest == .live)

        keepAwake.paneHoldsChanged(["air/t2"])

        #expect(indicator.awakeTextForTesting == nil, "another machine's hold lights this Mac's indicator")
        #expect(activity.latest == nil, "the dot stayed after the pane holds ended")
    }

    @Test func yourHoldsDetail_winsOverThePaneCount() {
        defer { menu.shutdown() }

        keepAwake.start(.turnedOff)
        keepAwake.paneHoldsChanged(["t1"])

        #expect(indicator.detailTextForTesting == nil)
    }
}
