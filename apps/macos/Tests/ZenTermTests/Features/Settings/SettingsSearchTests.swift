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

    @Test func ranksStrongNameMatchesBeforeIncidentalMatches() {
        let results = SettingsSearch.results(for: "a")
        #expect(
            results.dropFirst().allSatisfy { result in
                result.relevance <= results.first?.relevance ?? 0
            })
        #expect(results.contains { $0.row.name.localizedCaseInsensitiveContains("a") })
    }

    @Test func broadSearchKeepsEachPageTogether() {
        let results = SettingsSearch.results(for: "a")
        let groups = results.indices.filter { $0 == 0 || results[$0].page != results[$0 - 1].page }
        #expect(groups.count == Set(results.map(\.pageTitle)).count)
    }

    @Test func whitespaceOnlyQueryHasNoResults() {
        #expect(SettingsSearch.results(for: "  \n") == [])
    }

    @Test func findRoutingAndEscapeDecisionsAreBoundToSearchState() {
        #expect(SettingsSearch.handles(.command(.toggleSearch)))
        #expect(!SettingsSearch.handles(.command(.openSettings)))
        #expect(SettingsSearchEscape.decision(for: "font") == .clear)
        #expect(SettingsSearchEscape.decision(for: "  ") == .close)
    }

    @Test func openingAResultResolvesItsPageAndFocusKey() throws {
        let result = try #require(SettingsSearch.results(for: "font").first)
        let destination = SettingsSearch.destination(for: result)
        #expect(destination.page == .terminal)
        #expect(destination.focusKey == "font-family")
    }

    @Test func workspaceRankingPutsPageAndAddActionAheadOfIncidentalMatches() {
        let results = SettingsSearch.results(for: "workspa")
        #expect(results.prefix(2).map(\.row.name) == ["Workspaces", "Add Workspace"])
        #expect(results.filter { $0.row.name == "Add Workspace" }.count == 1)
        #expect(results.dropFirst().first?.activation == .addWorkspace)
    }

    @Test func commandSearchOnlyOffersSafeSettingsActions() {
        let results = SettingsSearch.results(for: "tool")
        #expect(results.contains { $0.row.name == "Add Tool Float" && $0.activation == .addToolFloat })
        #expect(results.contains { $0.row.name == "New Tool Float…" && $0.page == .shortcuts })
        #expect(!results.contains { $0.row.name == "Close Pane" })
    }

    @Test func duplicateResultsCollapseBySourceAndPage() {
        let results = SettingsSearch.results(for: "workspace")
        let keys = results.map { "\($0.pageTitle)|\($0.row.name)|\($0.activation)" }
        #expect(Set(keys).count == keys.count)
    }
}
