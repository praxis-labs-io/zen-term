import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsUnitTests {
    @Test(arguments: [
        ("font-size", SettingsUnit.points, 6.0...32), ("background-alpha", .percent, 0...100),
        ("cursor-thickness", .pixels, 1...12), ("scroll-multiplier", .times, 0.1...10),
        ("backdrop-alpha", .percent, 82...100), ("pane-gap", .pixels, 8...24),
        ("bottom-drawer-fraction", .percent, 10...90), ("right-drawer-fraction", .percent, 10...90),
        ("drawer-resize-step", .pixels, 4...400), ("max-drawer-fraction", .percent, 30...95),
        ("toast-duration", .seconds, 1...60), ("keep-awake-grace", .seconds, 0...600),
    ])
    func aStepperStopsWhereTheConfigClamps(_ key: String, _ unit: SettingsUnit, _ range: ClosedRange<Double>) {
        #expect(unit.shown(ConfigRange.of(key)) == range)
    }

    @Test func aPercentageIsWrittenAsAFraction() {
        #expect(SettingsUnit.percent.written(82) == 0.82)
        #expect(SettingsUnit.pixels.written(8) == 8)
    }
}
