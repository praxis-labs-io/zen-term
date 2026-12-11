import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ChipStyleConfigTests {
    private func parse(_ text: String) -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test func anAbsentKey_isLine() {
        #expect(parse("font-size = 13\n").chipStyle == .line)
    }

    @Test(arguments: [
        ("line", GeneralConfig.ChipStyle.line), ("neutral", .neutral), ("Neutral", .neutral),
        ("line-solid", .lineSolid), ("Line-Solid", .lineSolid),
    ])
    func eachValue_parsesToItsStyle(_ token: String, _ style: GeneralConfig.ChipStyle) {
        let config = parse("chip-style = \(token)\n")
        #expect(config.chipStyle == style)
        #expect(config.configDiagnostics.isEmpty)
    }

    @Test(arguments: ["solid", "filled", "chrome"])
    func anUnknownValue_fallsBackToLine_andIsDiagnosedOnTheRow(_ token: String) {
        let config = parse("chip-style = neutral\nchip-style = \(token)\n")
        #expect(config.chipStyle == .neutral, "a bad value keeps the value before it")
        #expect(parse("chip-style = \(token)\n").chipStyle == .line)
        #expect(config.configDiagnostics.contains { $0.scope == .setting(key: "chip-style") })
    }
}
