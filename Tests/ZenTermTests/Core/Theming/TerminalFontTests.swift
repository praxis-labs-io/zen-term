import AppKit
import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct TerminalFontTests {
    init() { TerminalFont.registerBundled() }

    @Test func aMissingFamilyResolvesToTheBundledFont() {
        #expect(TerminalFont.resolve("No Such Family", size: 13).familyName == "JetBrains Mono")
    }

    @Test(arguments: ["No Such Family", "Menlo"]) func anIconTheFontLacksComesFromTheSymbolsFont(family: String) {
        let icon = "\u{F07B}" as CFString
        let font = CTFontCreateForString(
            TerminalFont.resolve(family, size: 13), icon, CFRange(location: 0, length: CFStringGetLength(icon)))
        #expect(CTFontCopyFamilyName(font) as String == "Symbols Nerd Font")
    }
}
