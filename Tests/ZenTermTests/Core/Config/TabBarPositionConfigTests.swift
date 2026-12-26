import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct TabBarPositionConfigTests {
    private func parse(_ text: String) -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test(arguments: [
        ("", GeneralConfig.TabBarPosition.bottom), ("tab-bar-position = top\n", .top),
        ("tab-bar-position = Top\n", .top), ("tab-bar-position = bottom\n", .bottom),
    ])
    func eachValue_parsesToItsPosition(_ text: String, _ position: GeneralConfig.TabBarPosition) {
        let config = parse(text)
        #expect(config.tabBarPosition == position)
        #expect(config.configDiagnostics.isEmpty)
    }

    @Test func anUnknownValue_keepsTheValueBefore_andIsDiagnosedOnTheRow() {
        let config = parse("tab-bar-position = top\ntab-bar-position = left\n")
        #expect(config.tabBarPosition == .top)
        #expect(config.configDiagnostics.contains { $0.scope == .setting(key: "tab-bar-position") })
    }

    @Test(arguments: [(true, "bottom", true), (false, "bottom", false), (true, "top", true), (false, "top", true)])
    func aTabBarAtTheTop_keepsTheWindowButtons(_ chrome: Bool, _ position: String, _ shown: Bool) {
        let config = parse("window-chrome = \(chrome)\ntab-bar-position = \(position)\n")
        #expect(config.showsWindowButtons == shown)
        #expect(config.windowChrome == chrome, "the choice comes back with the tab bar at the bottom")
    }
}
