import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SettingsLandingTests {
    @Test func resetPlan_cancellationKeepsEveryValue() {
        let plan = SettingsResetPlan(keys: ["theme", "accent-color", "pane-headers"])
        let values = ["theme": "zen", "accent-color": "cyan", "pane-headers": "true", "shell": "zsh"]
        #expect(plan.applying(to: values, confirmed: false) == values)
    }

    @Test func resetPlan_confirmationRemovesOnlyPageKeys() {
        let plan = SettingsResetPlan(keys: ["theme", "accent-color", "pane-headers"])
        let values = ["theme": "zen", "accent-color": "cyan", "pane-headers": "true", "shell": "zsh"]
        #expect(plan.applying(to: values, confirmed: true) == ["shell": "zsh"])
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
        #expect(landing(.setting(key: "agent-notifications")) == "General")
        #expect(landing(.setting(key: "menu-bar-with-windows")) == "General")
        #expect(landing(.keybind(.splitVertical)) == "Shortcuts")
        #expect(landing(.keybindLine) == "Shortcuts")
        #expect(landing(.toolFloat(label: "x")) == "Tools")
        #expect(landing(.setting(key: "debug")) == nil)
    }
}
