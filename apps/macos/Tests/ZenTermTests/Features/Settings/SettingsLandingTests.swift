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

    @Test func everyConfigSettingHasSearchMetadata() {
        let expected = Set([
            "font-family", "font-size", "font-thicken", "cursor-style", "cursor-style-blink",
            "cursor-thickness", "background-alpha", "macos-option-as-alt",
            "scroll-multiplier", "shell", "shell-args", "tab-inherit-cwd", "tab-workspace-cwd",
            "theme", "accent-color",
            "window-chrome", "pane-headers", "machine-tiles", "machine-tile-titles",
            "backdrop-alpha", "pane-gap",
            "bottom-drawer-fraction", "tab-bar-position",
            "right-drawer-fraction", "drawer-resize-step", "max-drawer-fraction", "reduce-motion", "cursor-trail",
            "hide-toolbar-buttons", "icon-style", "agents", "agent-processes", "agent-notifications",
            "attention-toast", "completion-toast", "toast-duration", "keep-awake-display",
            "keep-awake-battery-stop", "keep-awake-grace", "automatic-update-checks", "menu-bar-with-windows",
        ])
        let indexed = Set(SettingsRowIndex.rows.compactMap(\.settingKey))
        #expect(indexed == expected)
    }

    @Test func mapsEachDiagnosticScopeToItsSection() {
        func landing(_ scope: ConfigWarning.Scope) -> String? {
            SettingsLanding(scope).navTitle
        }
        #expect(landing(.setting(key: "font-size")) == "Terminal")
        #expect(landing(.setting(key: "cursor-style")) == "Terminal")
        #expect(landing(.setting(key: "background-alpha")) == "Terminal")
        #expect(landing(.setting(key: "reduce-motion")) == "Appearance")
        #expect(landing(.setting(key: "cursor-trail")) == "Appearance")
        #expect(landing(.setting(key: "backdrop-alpha")) == "Appearance")
        #expect(landing(.setting(key: "agent-notifications")) == "Agents")
        #expect(landing(.setting(key: "agents")) == "Agents")
        #expect(landing(.setting(key: "agent-processes")) == "Agents")
        #expect(landing(.setting(key: "menu-bar-with-windows")) == "General")
        #expect(landing(.keybind(.command(.splitVertical))) == "Shortcuts")
        #expect(landing(.keybindLine) == "Shortcuts")
        #expect(landing(.toolFloat(label: "x")) == "Tools")
        #expect(landing(.setting(key: "debug")) == nil)
    }
}
