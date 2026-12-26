import AppKit
import Testing
import ZenTermAppTestSupport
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

    @Test(arguments: [1, -1])
    func aHeldButton_pausesWhileThePointerIsOutside_andEndsOnRelease(direction: Int) throws {
        let clock = ManualClock()
        var press = NumberStepper.HeldPress.inside
        var checked: IconButton?
        var steps = 0
        let stepper = NumberStepper(
            range: -100...100, step: 1, unit: "", value: 0, clock: clock,
            heldPress: {
                checked = $0
                return press
            })
        stepper.onChange = { _ in steps += 1 }
        let button = direction > 0 ? stepper.plus : stepper.minus

        button.mouseDown(with: try mouse(.leftMouseDown))
        #expect(steps == 1)
        clock.advance(by: NSEvent.keyRepeatDelay)
        #expect(steps == 2)
        #expect(checked === button)

        press = .outside
        for _ in 0..<5 { clock.advance(by: NSEvent.keyRepeatInterval) }
        #expect(steps == 2)

        press = .inside
        clock.advance(by: NSEvent.keyRepeatInterval)
        #expect(steps == 3)
        #expect(stepper.value == Double(3 * direction))

        press = .outside
        clock.advance(by: NSEvent.keyRepeatInterval)
        button.mouseUp(with: try mouse(.leftMouseUp))
        #expect(!clock.hasPendingWork)
    }

    @Test func aHeldButton_endsWhenItsReleaseNeverArrives() throws {
        let clock = ManualClock()
        var press = NumberStepper.HeldPress.outside
        let stepper = NumberStepper(
            range: 0...10, step: 1, unit: "", value: 0, clock: clock, heldPress: { _ in press })
        stepper.plus.mouseDown(with: try mouse(.leftMouseDown))
        clock.advance(by: NSEvent.keyRepeatDelay)
        #expect(clock.hasPendingWork)

        press = .ended
        clock.advance(by: NSEvent.keyRepeatInterval)
        #expect(!clock.hasPendingWork)
        #expect(stepper.value == 1)
    }

    private func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
