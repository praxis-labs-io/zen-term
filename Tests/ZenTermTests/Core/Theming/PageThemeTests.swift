import Foundation
import TerminalKit
import Testing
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

    @Test func aLinkReadsOnThePageAndInEveryCallout_inEveryBundledTheme() throws {
        let surfaces = ["--zen-background"] + PageTheme.calloutHues.map { "--zen-callout-\($0.kind)-fill" }
        for (theme, variables) in try bundledVariables() {
            let link = try color("--zen-link", in: variables)
            let accent = try color("--zen-accent", in: variables)
            var accentReads = true
            for surface in surfaces {
                let fill = try color(surface, in: variables)
                let contrast = ChromeThemeDeriver.contrastRatio(link, fill)
                #expect(contrast >= 4.5, "\(theme) link on \(surface) is \(contrast)")
                accentReads = accentReads && ChromeThemeDeriver.contrastRatio(accent, fill) >= 4.5
            }
            #expect((link == accent) == accentReads, "\(theme) shifts an accent only when it falls short")
        }
    }

    @Test func aMarkdownLinkTakesTheLinkColor() throws {
        let stylesheet = try #require(MarkdownPage.renderer).stylesheet
        #expect(stylesheet.contains(".markdown a {\n    color: var(--zen-link);"))
    }

    private func bundledVariables() throws -> [(theme: String, variables: [String: String])] {
        try ThemeCatalog.bundled.map { entry in
            let url = try #require(ThemeCatalog.bundledURL(for: entry.token))
            let terminal = GhosttyThemeParser.parse(
                try String(contentsOf: url, encoding: .utf8), fontName: "Menlo", fontSize: 12, fallback: Theme.zenInk)
            return (entry.token, PageTheme.variables(AppTheme(terminal: terminal)))
        }
    }

    private func color(_ name: String, in variables: [String: String]) throws -> TerminalColor {
        try #require(variables[name].flatMap(TerminalColor.init(hex:)))
    }

    @Test func theMarkdownStylesheetIsBuiltOnTheBase() throws {
        let base = try #require(PageTheme.base, "the app ships no base stylesheet")
        #expect(try #require(MarkdownPage.renderer).stylesheet.hasPrefix(base))
    }

    @Test func theStylesheetHoldsNoLiteralColorFontSizeOrRadius() throws {
        let stylesheet = try #require(MarkdownPage.renderer).stylesheet
        let unthemed = stylesheet.replacing(#/var\(--zen-[a-z0-9-]+\)/#, with: "")

        #expect(unthemed.firstMatch(of: #/\#[0-9a-fA-F]{3,8}\b|\b(rgba?|hsla?|color)\(/#) == nil, "a literal color")
        #expect(unthemed.firstMatch(of: #/[0-9.]+(px|pt|em|rem|ex|ch|vw|vh)\b/#) == nil, "a literal size")
        #expect(unthemed.firstMatch(of: #/font-family:\s*[^;\s]/#) == nil, "a literal font")
        #expect(unthemed.firstMatch(of: #/font-size:\s*[^;\s]/#) == nil, "a literal font size")
        #expect(unthemed.firstMatch(of: #/border-radius:\s*[1-9]/#) == nil, "a literal radius")
        let named = #/:\s*(white|black|red|green|blue|gray|grey|silver|yellow|orange|purple)\b/#
        #expect(unthemed.firstMatch(of: named) == nil, "a named color")
    }

    @Test func theThemeCarriesEveryVariableTheStylesheetReads() throws {
        let stylesheet = try #require(MarkdownPage.renderer).stylesheet
        let read = Set(stylesheet.matches(of: #/var\((--zen-[a-z0-9-]+)\)/#).map { String($0.output.1) })
        let theme = PageTheme.variables()

        #expect(read.subtracting(theme.keys).isEmpty, "unset: \(read.subtracting(theme.keys).sorted())")
    }
}
