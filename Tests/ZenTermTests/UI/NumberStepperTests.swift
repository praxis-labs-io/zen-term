import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct NumberStepperTests {
    @Test(arguments: [(0.0, 0.0, 56.0), (30.0, 8.0, 56.0), (60.2, 9.1, 88.0), (120.0, 20.0, 112.0)])
    func fieldWidthFitsDraftAndSuffix(textWidth: Double, suffixWidth: Double, expected: Double) {
        #expect(Double(NumberStepper.fieldWidth(textWidth: textWidth, suffixWidth: suffixWidth)) == expected)
    }

    @Test func stepsFromATypedValueBetweenSteps() {
        var number = StepperValue(range: 0...10, step: 2, value: 4)
        let accepted = number.type("5")
        #expect(accepted)
        let advanced = number.advance(1)
        #expect(advanced)
        #expect(number.value == 7)
    }

    @Test func fractionalStepsDoNotAccumulateDisplayNoise() {
        var number = StepperValue(range: 0...1, step: 0.1, value: 0.2)
        let advanced = number.advance(1)
        #expect(advanced)
        #expect(number.text == "0.3")
    }

    @Test func clampsAtBothEndsAndStops() {
        var number = StepperValue(range: 0...5, step: 2, value: 4)
        let toUpper = number.advance(1)
        #expect(toUpper)
        #expect(number.value == 5)
        let pastUpper = number.advance(1)
        #expect(!pastUpper)
        let acceptedLower = number.type("1")
        #expect(acceptedLower)
        let toLower = number.advance(-1)
        #expect(toLower)
        #expect(number.value == 0)
        let pastLower = number.advance(-1)
        #expect(!pastLower)
    }

    @Test func invalidDraftPreservesTheLastValidValue() {
        var number = StepperValue(range: 0...10, step: 1, value: 3)
        for text in ["", "bad", "-1", "11", "nan"] {
            let accepted = number.type(text)
            #expect(!accepted)
            #expect(number.value == 3)
        }
    }

    @Test(arguments: [1000.0, 0.0000001, 3.125])
    func displayedValuesRoundTrip(value: Double) {
        var number = StepperValue(range: 0...2000, step: 1, value: value)
        let text = number.text
        let parsed = number.type(text)
        #expect(parsed)
        #expect(number.value == value)
    }
}
