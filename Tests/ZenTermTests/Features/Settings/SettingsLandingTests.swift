import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsLandingTests {
    @Test func resetPlan_cancelDoesNotCallWriter() {
        let plan = SettingsResetPlan(keys: ["theme", "accent-color", "pane-headers"])
        var writes: [[String]] = []
        plan.resolve(confirmed: false) { writes.append($0.sorted()) }
        #expect(writes.isEmpty)
    }

    @Test func resetPlan_confirmPassesOnlyPageKeysToWriter() {
        let plan = SettingsResetPlan(keys: ["theme", "accent-color", "pane-headers"])
        var writes: [[String]] = []
        plan.resolve(confirmed: true) { writes.append($0.sorted()) }
        #expect(writes == [["accent-color", "pane-headers", "theme"]])
    }

    @Test func mapsEachDiagnosticScopeToItsSection() {
        func landing(_ scope: ConfigDiagnostic.Scope) -> String? {
            SettingsLanding(scope).navTitle
        }
        #expect(landing(.setting(key: "font-size")) == "Terminal")
        #expect(landing(.setting(key: "cursor-style")) == "Terminal")
        #expect(landing(.setting(key: "background-alpha")) == "Terminal")
        #expect(landing(.setting(key: "reduce-motion")) == "Appearance")
        #expect(landing(.setting(key: "backdrop-alpha")) == "Appearance")
        #expect(landing(.setting(key: "agent-notifications")) == "Agents")
        #expect(landing(.setting(key: "agents")) == "Agents")
        #expect(landing(.setting(key: "agent-processes")) == "Agents")
        #expect(landing(.setting(key: "menu-bar-with-windows")) == "General")
        #expect(landing(.keybind(.splitVertical)) == "Shortcuts")
        #expect(landing(.keybindLine) == "Shortcuts")
        #expect(landing(.toolFloat(label: "x")) == "Tools")
        #expect(landing(.setting(key: "debug")) == nil)
    }
}
