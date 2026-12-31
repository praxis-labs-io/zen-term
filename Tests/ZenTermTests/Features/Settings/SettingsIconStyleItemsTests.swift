import AppKit
import Testing
import ZenTermCore

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SettingsIconStyleItemsTests {
    @Test func appearanceUsesTheProductionIconStyleOptions() {
        #expect(
            SettingsAppearanceSection.iconStyleOptions == ["Solid", "Tinted", "Neutral"])
    }

    @Test func appearanceIconStyleOptionsMatchConfigCases() {
        #expect(
            SettingsAppearanceSection.iconStyleOptions
                == IconStyle.allCases.map(\.displayName))
    }
}
