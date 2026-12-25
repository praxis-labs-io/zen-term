import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsNumberConversionTests {
    @Test func percentageRoundTripsThroughStoredFraction() {
        let displayed = 37.0
        #expect(SettingsNumberConversion.percent(SettingsNumberConversion.fraction(displayed)) == displayed)
    }

    @Test func integerStepperRejectsFractionalTypedValues() {
        #expect(!SettingsNumberConversion.isWhole(2.5))
        #expect(SettingsNumberConversion.isWhole(3))
    }
}
