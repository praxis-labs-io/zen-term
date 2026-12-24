import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct NumberStepperTests {
    @Test func stepping_movesByTheConfiguredStep() {
        let stepper = NumberStepper(range: 0...10, step: 2, unit: "px", value: 4)

        stepper.step(by: 1)

        #expect(stepper.value == 6)
    }

    @Test func stepping_clampsAtBothEnds() {
        let stepper = NumberStepper(range: 0...5, step: 2, unit: "px", value: 4)

        stepper.step(by: 1)
        #expect(stepper.value == 5)
        stepper.step(by: 1)
        #expect(stepper.value == 5)
        stepper.step(by: -1)
        stepper.step(by: -1)
        stepper.step(by: -1)
        #expect(stepper.value == 0)
    }

    @Test func typedValue_mayFallBetweenSteps() {
        let stepper = NumberStepper(range: 0...10, step: 2, unit: "px", value: 4)
        var changes: [Double] = []
        stepper.onChange = { changes.append($0) }

        stepper.setText("5")

        #expect(stepper.value == 5)
        #expect(changes == [5])
    }
}
