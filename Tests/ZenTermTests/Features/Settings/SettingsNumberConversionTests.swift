import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsNumberConversionTests {
    @Test func percentageRoundTripsThroughStoredFraction() {
        #expect(SettingsNumberConversion.fraction(37) == 0.37)
        #expect(SettingsNumberConversion.percent(0.37) == 37)
        let percent = SettingsNumberConversion.percent(0.371234)
        #expect(percent == 37.1234)
        #expect(abs(SettingsNumberConversion.fraction(percent) - 0.371234) < 0.0000001)
    }

    @Test func integerStepperRejectsFractionalTypedValues() {
        #expect(!SettingsNumberConversion.isWhole(2.5))
        #expect(SettingsNumberConversion.isWhole(3))
    }
}
