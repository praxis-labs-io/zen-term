import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct TerminalFontTests {
    @Test func aMissingFamilyResolvesToTheBundledFont() {
        TerminalFont.registerBundled()
        #expect(TerminalFont.resolve("No Such Family", size: 13).familyName == "JetBrains Mono")
    }
}
