import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsSearchTests {
    @Test func matchesNameDescriptionGroupAndConfigKey() {
        #expect(SettingsSearch.results(for: "accent").contains { $0.row.settingKey == "accent-color" })
        #expect(SettingsSearch.results(for: "Tint strength").contains { $0.row.settingKey == "backdrop-alpha" })
        #expect(SettingsSearch.results(for: "Notifications").contains { $0.page == .general })
        #expect(SettingsSearch.results(for: "pane-gap").contains { $0.row.settingKey == "pane-gap" })
    }

    @Test func keepsRowsGroupedInNavigationOrder() {
        let results = SettingsSearch.results(for: "a")
        let pages = results.map(\.page)
        let order = SettingsRowIndex.pages.map(\.0)
        let pageOrder = pages.reduce(into: [SettingsLanding]()) { result, page in
            if result.last != page { result.append(page) }
        }.compactMap(order.firstIndex)
        #expect(pageOrder == pageOrder.sorted())
    }

    @Test func whitespaceOnlyQueryHasNoResults() {
        #expect(SettingsSearch.results(for: "  \n") == [])
    }

    @Test func findRoutingAndEscapeDecisionsAreBoundToSearchState() {
        #expect(SettingsSearch.handles(.toggleSearch))
        #expect(!SettingsSearch.handles(.openSettings))
        #expect(SettingsSearchEscape.decision(for: "font") == .clear)
        #expect(SettingsSearchEscape.decision(for: "  ") == .close)
    }

    @Test func openingAResultResolvesItsPageAndFocusKey() {
        let result = SettingsSearch.results(for: "font").first!
        let destination = SettingsSearch.destination(for: result)
        #expect(destination.page == .terminal)
        #expect(destination.focusKey == "font-family")
    }
}
