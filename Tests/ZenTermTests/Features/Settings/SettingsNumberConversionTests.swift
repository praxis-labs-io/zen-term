import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsNumberConversionTests {
    @Test func percentageRoundTripsThroughStoredFraction() {
        #expect(SettingsNumberConversion.fraction(37) == 0.37)
        #expect(SettingsNumberConversion.percent(0.37) == 37)
    }

    @Test func integerStepperRejectsFractionalTypedValues() {
        #expect(!SettingsNumberConversion.isWhole(2.5))
        #expect(SettingsNumberConversion.isWhole(3))
    }
}
