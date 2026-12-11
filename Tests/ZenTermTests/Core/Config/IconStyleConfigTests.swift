import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct IconStyleConfigTests {
    private func parse(_ text: String) -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test func anAbsentKey_isTinted() {
        #expect(parse("font-size = 13\n").iconStyle == .tinted)
    }

    @Test(arguments: [
        ("tinted", GeneralConfig.IconStyle.tinted), ("neutral", .neutral), ("Neutral", .neutral),
        ("solid", .solid), ("Solid", .solid),
    ])
    func eachValue_parsesToItsStyle(_ token: String, _ style: GeneralConfig.IconStyle) {
        let config = parse("icon-style = \(token)\n")
        #expect(config.iconStyle == style)
        #expect(config.configDiagnostics.isEmpty)
    }

    @Test(arguments: ["line", "line-solid", "filled"])
    func anUnknownValue_fallsBackToTheDefault_andIsDiagnosedOnTheRow(_ token: String) {
        let config = parse("icon-style = neutral\nicon-style = \(token)\n")
        #expect(config.iconStyle == .neutral, "a bad value keeps the value before it")
        #expect(parse("icon-style = \(token)\n").iconStyle == .tinted)
        #expect(config.configDiagnostics.contains { $0.scope == .setting(key: "icon-style") })
    }
}
