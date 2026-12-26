import AppKit
import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsFocusTraversalTests {
    @Test func aDisabledFocusedActionKeepsItsNearestAvailableAnchor() {
        let stops = [true, false, true, true]

        #expect(SettingsFormSection.focusAnchorIndex(available: stops, current: 1, delta: 1) == 0)
        #expect(SettingsFormSection.focusAnchorIndex(available: stops, current: 1, delta: -1) == 1)
    }

    @Test func anUnavailableCurrentStopDoesNotInventAnAnchor() {
        #expect(SettingsFormSection.focusAnchorIndex(available: [true], current: 2, delta: 1) == nil)
    }

    @Test func disabledControlsAreNotFocusStops() {
        let section = MixedAvailabilitySection()
        _ = section.makeDetailView()

        let stops = section.detailStops()

        #expect(stops.compactMap { ($0 as? ToggleSwitch)?.accessibilityLabel() } == ["Before", "After"])
        #expect(!stops.contains { $0 is SegmentedControl })
        #expect(stops.contains { $0 is NSTextField })
        #expect(stops.last is AppButton)
    }
}

private final class MixedAvailabilitySection: SettingsFormSection {
    override func populate() {
        addGroup("Group") {
            self.addToggleRow(key: "before", caption: "Before", blurb: nil, read: { _ in true })
            self.addToggleRow(
                key: "disabled", caption: "Disabled", blurb: nil, read: { _ in true }, enabled: { _ in false })
            let segmented = SegmentedControl(options: ["One", "Two"], selectedIndex: 0) { _ in }
            segmented.isEnabled = false
            self.addCustomRow(
                key: "segmented", caption: "Segmented", description: nil, control: segmented, focusStop: segmented,
                width: nil, refresh: {})
            self.addTextRow(key: "text", caption: "Text", blurb: nil, placeholder: "", read: { _ in "" })
            self.addToggleRow(key: "after", caption: "After", blurb: nil, read: { _ in true })
        }
    }
}
