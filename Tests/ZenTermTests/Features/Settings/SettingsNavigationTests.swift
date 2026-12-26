import Testing

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
struct SettingsNavigationTests {
    @Test func movingUpFromMachinesProtectsTheDraftBeforeDeferringShortcuts() {
        #expect(
            SettingsNavigation.resolve(
                busy: false, covered: false, protectsDraft: true, dirty: true, passingShortcuts: true) == .confirm)
        #expect(
            SettingsNavigation.resolve(
                busy: true, covered: false, protectsDraft: true, dirty: true, passingShortcuts: true) == .blocked)
        #expect(
            SettingsNavigation.resolve(
                busy: false, covered: false, protectsDraft: true, dirty: false, passingShortcuts: true)
                == .deferShortcuts)
    }

    @Test func aRetainedSupportDraftDoesNotRequireDiscardOnNavigation() {
        #expect(
            SettingsNavigation.resolve(
                busy: false, covered: false, protectsDraft: false, dirty: true, passingShortcuts: false) == .select)
        #expect(
            SettingsNavigation.resolve(
                busy: false, covered: false, protectsDraft: true, dirty: false, passingShortcuts: false) == .select)
    }
}
