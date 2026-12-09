import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct NavRowTests {
    private final class ThemeRecorder: NSView, ThemeReapplying {
        var reapplied = 0
        func reapplyTheme() { reapplied += 1 }
    }

    @Test func aThemeChange_reachesTheHoverAccessoryWhileItIsOutOfTheRow() {
        let row = NavRow(title: "Terminal", focusesOnClick: true) {}
        let plus = ThemeRecorder()
        row.setHoverAccessory(plus)
        #expect(plus.superview == nil, "premise: the accessory waits outside the row until hover")

        row.reapplyThemeTree()

        #expect(plus.reapplied == 1, "the accessory comes back on hover in the old theme")
    }

    @Test func accessibility_announcesAButtonWithItsTitleDetailAndSelection() {
        var activations = 0
        let row = NavRow(title: "Terminal", focusesOnClick: true) { activations += 1 }
        row.setDetail("main")
        row.isCurrent = true

        #expect(row.isAccessibilityElement())
        #expect(row.accessibilityRole() == .button)
        #expect(row.accessibilityLabel() == "Terminal")
        #expect(row.accessibilityValue() as? String == "main")
        #expect(row.isAccessibilitySelected())
        row.isCurrent = false
        #expect(!row.isAccessibilitySelected())

        #expect(row.accessibilityPerformPress())
        #expect(activations == 1)
    }
}
