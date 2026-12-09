import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SegmentedControlTests {
    @Test func eachSegmentIsARadioButtonVoiceOverCanPress() {
        var changes: [Int] = []
        let control = SegmentedControl(options: ["Off", "Auto", "On"], selectedIndex: 0) { changes.append($0) }
        let segment = control.segmentsForTesting[1]

        #expect(control.accessibilityRole() == .radioGroup)
        #expect(segment.accessibilityRole() == .radioButton)
        #expect(segment.accessibilityLabel() == "Auto")
        #expect(segment.accessibilityPerformPress())

        #expect(changes == [1])
        #expect(segment.accessibilityValue() as? Bool == true)
    }
}
