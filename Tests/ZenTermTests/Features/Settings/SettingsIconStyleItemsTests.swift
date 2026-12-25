import AppKit
import Testing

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
                == GeneralConfig.IconStyle.allCases.map(\.displayName))
    }
}
