import AppKit
import CoreText

enum FontFamilyCatalog {
    struct Choice: Equatable {
        let family: String
        let note: String?
    }

    /// Compares glyph widths because Nerd Font families leave the system's fixed-pitch trait unset.
    @concurrent
    static func installedMonospaced() async -> [String] {
        let families = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        return families.filter { !$0.hasPrefix(".") && hasEqualAdvances($0) }
    }

    static func choices(
        installed: [String], current: String, builtIn: String, resolves: (String) -> Bool
    ) -> [Choice] {
        var families = installed.filter { !matches($0, builtIn) } + [builtIn]
        let isListed = families.contains { matches($0, current) }
        if !isListed { families.append(current) }
        return families.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { family in
            if family == builtIn { return Choice(family: family, note: "Default") }
            let isMissing = !isListed && family == current && !resolves(family)
            return Choice(family: family, note: isMissing ? "Not Installed" : nil)
        }
    }

    static func index(of family: String, in choices: [Choice]) -> Int {
        choices.firstIndex { matches($0.family, family) } ?? 0
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    private nonisolated static func hasEqualAdvances(_ family: String) -> Bool {
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        let characters = Array("iMW0.".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count) else { return false }
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        return advances.allSatisfy { abs($0.width - advances[0].width) < 0.01 }
    }
}
