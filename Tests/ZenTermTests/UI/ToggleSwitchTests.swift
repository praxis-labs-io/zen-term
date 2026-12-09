import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ToggleSwitchTests {
    @Test func accessibility_isASwitchWhoseValueFollowsTheState() {
        let control = ToggleSwitch { _ in }

        #expect(control.accessibilityRole() == .checkBox)
        #expect(control.accessibilitySubrole() == .switch)
        #expect(control.accessibilityValue() as? NSNumber == 0)

        _ = control.accessibilityPerformPress()
        #expect(control.accessibilityValue() as? NSNumber == 1)
    }

    @Test func accessibilityPress_flips_unlessDisabled() {
        var changes: [Bool] = []
        let control = ToggleSwitch { changes.append($0) }

        #expect(control.accessibilityPerformPress())
        control.isEnabled = false
        #expect(!control.accessibilityPerformPress())

        #expect(changes == [true])
        #expect(control.isOn)
    }

    @Test func setOn_switchesWithoutReporting() {
        var changes: [Bool] = []
        let control = ToggleSwitch { changes.append($0) }

        control.setOn(true)

        #expect(control.isOn)
        #expect(changes.isEmpty)
        #expect(control.accessibilityValue() as? NSNumber == 1)
    }
}
