import Foundation
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageThemeTests {
    @Test func theVariablesComeFromTheThemeGiven() {
        var terminal = Theme.zenInk
        terminal.background = TerminalColor(red: 250, green: 248, blue: 240)
        terminal.foreground = TerminalColor(red: 20, green: 20, blue: 30)
        let theme = AppTheme(terminal: terminal)

        let variables = PageTheme.variables(theme)

        #expect(variables["--zen-background"] == theme.chrome.background.hex)
        #expect(variables["--zen-accent"] == theme.chrome.accent.hex)
        #expect(variables["--zen-color-scheme"] == "light")
    }

    @Test func everyCalloutTitleReadsOnItsBox_inEveryBundledTheme() throws {
        for (theme, variables) in try bundledVariables() {
            for (kind, _) in PageTheme.calloutHues {
                let title = try color("--zen-callout-\(kind)", in: variables)
                let box = try color("--zen-callout-\(kind)-fill", in: variables)
                let contrast = ChromeThemeDeriver.contrastRatio(title, box)
                #expect(contrast >= 4.5, "\(theme) \(kind) is \(contrast)")
            }
        }
    }

    @Test func aLinkReadsOnThePageAndInEveryCallout_inEveryBundledThemeAndAccent() throws {
        for accent in AccentSlot.allCases {
            for (theme, variables) in try bundledVariables(accent: accent) {
                let page = try color("--zen-background", in: variables)
                let boxes = try PageTheme.calloutHues.map { try color("--zen-callout-\($0.kind)-fill", in: variables) }
                let surfaces = [page] + boxes
                let ink = try color("--zen-terminal-foreground", in: variables)
                let chips = try surfaces.map { try composite(ink, "--zen-fill-rest", over: $0, in: variables) }
                for (name, fills) in [("--zen-link", surfaces), ("--zen-link-code", chips)] {
                    let link = try color(name, in: variables)
                    let lowest = lowestContrast(link, fills)
                    #expect(lowest >= 4.5, "\(theme) \(accent) \(name) is \(lowest)")
                    let plain = try color("--zen-accent", in: variables)
                    let accentReads = lowestContrast(plain, fills) >= 4.5
                    #expect((link == plain) == accentReads, "\(theme) \(accent) \(name) shifts too soon")
                }
            }
        }
    }

    @Test func aMarkdownLinkTakesTheLinkColor() throws {
        let stylesheet = try #require(MarkdownPage.renderer).stylesheet
        #expect(stylesheet.contains(".markdown a {\n    color: var(--zen-link);"))
        #expect(stylesheet.contains(".markdown a code {\n    color: var(--zen-link-code);"))
    }

    private func lowestContrast(_ color: TerminalColor, _ fills: [TerminalColor]) -> Double {
        fills.map { ChromeThemeDeriver.contrastRatio(color, $0) }.min() ?? 0
    }

    private func composite(
        _ ink: TerminalColor, _ name: String, over base: TerminalColor, in variables: [String: String]
    ) throws -> TerminalColor {
        let value = try #require(variables[name])
        let alpha = try #require(value.split(separator: " ").last.flatMap { Double($0.dropLast()) })
        func mix(_ top: UInt8, _ bottom: UInt8) -> UInt8 {
            UInt8((Double(top) * alpha + Double(bottom) * (1 - alpha)).rounded())
        }
        return TerminalColor(
            red: mix(ink.red, base.red), green: mix(ink.green, base.green), blue: mix(ink.blue, base.blue))
    }

    private static let bundledTerminals: Result<[(token: String, terminal: TerminalTheme)], Error> = Result {
        try ThemeCatalog.bundled.map { entry in
            guard let url = ThemeCatalog.bundledURL(for: entry.token) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let terminal = GhosttyThemeParser.parse(
                try String(contentsOf: url, encoding: .utf8), fontName: "Menlo", fontSize: 12, fallback: Theme.zenInk)
            return (entry.token, terminal)
        }
    }

    private func bundledVariables(accent: AccentSlot? = nil) throws -> [(theme: String, variables: [String: String])] {
        try Self.bundledTerminals.get().map { (token, terminal) in
            (token, PageTheme.variables(AppTheme(terminal: terminal, accent: accent)))
        }
    }

    private func color(_ name: String, in variables: [String: String]) throws -> TerminalColor {
        try #require(variables[name].flatMap(TerminalColor.init(hex:)))
    }

    @Test func theMarkdownStylesheetIsBuiltOnTheBase() throws {
        let base = try #require(PageTheme.base, "the app ships no base stylesheet")
        #expect(try #require(MarkdownPage.renderer).stylesheet.hasPrefix(base))
    }

    @Test func eachStylesheetHoldsNoLiteralColorFontSizeOrRadius() throws {
        let stylesheet =
            try #require(MarkdownPage.renderer).stylesheet + #require(PageTheme.file)
            + #require(TablePage.table).stylesheet
        let unthemed = stylesheet.replacing(#/var\(--zen-[a-z0-9-]+\)/#, with: "")

        #expect(unthemed.firstMatch(of: #/\#[0-9a-fA-F]{3,8}\b|\b(rgba?|hsla?|color)\(/#) == nil, "a literal color")
        #expect(unthemed.firstMatch(of: #/[0-9.]+(px|pt|em|rem|ex|ch|vw|vh)\b/#) == nil, "a literal size")
        #expect(unthemed.firstMatch(of: #/font-family:\s*[^;\s]/#) == nil, "a literal font")
        #expect(unthemed.firstMatch(of: #/font-size:\s*[^;\s]/#) == nil, "a literal font size")
        #expect(unthemed.firstMatch(of: #/border-radius:\s*[1-9]/#) == nil, "a literal radius")
        let named = #/:\s*(white|black|red|green|blue|gray|grey|silver|yellow|orange|purple)\b/#
        #expect(unthemed.firstMatch(of: named) == nil, "a named color")
    }

    @Test func theThemeCarriesEveryVariableTheStylesheetsRead() throws {
        let stylesheet =
            try #require(MarkdownPage.renderer).stylesheet + #require(PageTheme.file)
            + #require(MarkdownPage.code).stylesheet + #require(TablePage.table).stylesheet
        let read = Set(stylesheet.matches(of: #/var\((--zen-[a-z0-9-]+)\)/#).map { String($0.output.1) })
        let theme = PageTheme.variables()

        #expect(read.subtracting(theme.keys).isEmpty, "unset: \(read.subtracting(theme.keys).sorted())")
    }
}
