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
}
