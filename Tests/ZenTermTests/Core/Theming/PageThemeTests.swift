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

    @Test func aMarkdownLinkTakesTheLinkColor() throws {
        let stylesheet = try #require(MarkdownPage.renderer).stylesheet
        #expect(stylesheet.contains(".markdown a {\n    color: var(--zen-link);"))
        #expect(stylesheet.contains(".markdown a code {\n    color: var(--zen-link-code);"))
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
