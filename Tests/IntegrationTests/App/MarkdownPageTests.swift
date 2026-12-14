import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class MarkdownPageTests {
    private let folder = FileManager.default.temporaryDirectory.appending(
        path: "MarkdownPageTests-\(UUID().uuidString)")
    private var pages: [PageSurface] = []

    static let notes = """
        # Release notes

        Some *emphasis* and `inline code`.

        | Name | Count |
        | ---- | ----- |
        | pears | 3 |

        - [ ] write the docs
        - [x] ship the build

        ```swift
        let answer = 42
        ```

        ![a dot](dot.png)
        """

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.notes.write(to: folder.appending(path: "notes.md"), atomically: true, encoding: .utf8)
        let dot = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try #require(dot?.representation(using: .png, properties: [:])).write(to: folder.appending(path: "dot.png"))
    }

    isolated deinit {
        for page in pages { page.end() }
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ name: String = "notes.md", theme: [String: String] = MarkdownPage.theme()) async throws
        -> PageSurface
    {
        let renderer: PageMarkdown = try #require(MarkdownPage.renderer, "the app ships no renderer")
        let page = PageSurface(markdown: renderer)
        pages.append(page)
        page.markdownTheme = theme
        page.load(folder.appending(path: name))
        let load = await page.settled(within: 10)
        #expect(load.error == nil, "\(load)")
        return page
    }

    private func value(_ script: String, in page: PageSurface) async throws -> String {
        try await page.evaluate("return \(script)", within: 5)
    }

    @Test func aMarkdownFileRendersItsHeadingsTablesTaskListsCodeAndRelativeImages() async throws {
        let page = try await open()

        #expect(try await value("document.querySelector('h1')?.textContent", in: page) == "\"Release notes\"")
        #expect(try await value("document.querySelector('td')?.textContent", in: page) == "\"pears\"")
        #expect(
            try await value("[...document.querySelectorAll('li.task input')].map((box) => box.checked)", in: page)
                == "[false,true]")
        #expect(
            try await value("document.querySelector('pre code.language-swift')?.textContent", in: page)
                == "\"let answer = 42\\n\"")
        let image = "document.querySelector('img')"
        #expect(
            try await page.evaluate(
                "const image = \(image); await image.decode(); return image.naturalWidth", within: 5) == "2",
            "the relative image did not load")
    }

    @Test func aDotMarkdownFileRendersAsADotMdFileDoes() async throws {
        try Self.notes.write(to: folder.appending(path: "notes.markdown"), atomically: true, encoding: .utf8)
        let page = try await open("notes.markdown")

        #expect(try await value("document.querySelector('h1')?.textContent", in: page) == "\"Release notes\"")
    }

    @Test func readingAMarkdownPageReturnsTheRenderedText_notTheSource() async throws {
        let page = try await open()

        let text = try await page.text(within: 5)

        #expect(text.contains("Release notes"))
        #expect(!text.contains("# Release"), "the read returned the Markdown source: \(text)")
        #expect(!text.contains("| ----"), "the read returned the table's source: \(text)")
    }

    @Test func rawHTMLRendersAsText() async throws {
        try "<iframe src='about:blank'></iframe>".write(
            to: folder.appending(path: "markup.md"), atomically: true, encoding: .utf8)
        let page = try await open("markup.md")

        #expect(try await value("document.querySelector('iframe') === null", in: page) == "true")
        #expect(try await page.text(within: 5).contains("<iframe"))
    }

    @Test func aTextFileStaysText() async throws {
        try "# not a heading".write(to: folder.appending(path: "plain.txt"), atomically: true, encoding: .utf8)
        let page = try await open("plain.txt")

        #expect(try await value("document.querySelector('h1') === null", in: page) == "true")
        #expect(try await page.text(within: 5).contains("# not a heading"))
    }

    @Test func aNewThemeRecolorsAnOpenPageWithoutAReload() async throws {
        var theme = MarkdownPage.theme()
        theme["--zen-background"] = "#102030"
        let page = try await open(theme: theme)
        _ = try await page.evaluate("window.loadedOnce = true", within: 5)
        let background = "getComputedStyle(document.documentElement).backgroundColor"
        #expect(try await value(background, in: page) == "\"rgb(16, 32, 48)\"")

        theme["--zen-background"] = "#405060"
        page.markdownTheme = theme

        await waitUntil("the page to take the new background") {
            try await self.value(background, in: page) == "\"rgb(64, 80, 96)\""
        }
        #expect(try await value("window.loadedOnce === true", in: page) == "true", "the new theme reloaded the page")
    }

    @Test func aPageLoadedAfterAThemeChangeTakesTheNewTheme() async throws {
        var theme = MarkdownPage.theme()
        theme["--zen-background"] = "#102030"
        let page = try await open(theme: theme)
        theme["--zen-background"] = "#405060"
        page.markdownTheme = theme

        page.reload()
        #expect(await page.settled(within: 10).error == nil)

        #expect(
            try await value("getComputedStyle(document.documentElement).backgroundColor", in: page)
                == "\"rgb(64, 80, 96)\"")
    }

    @Test func headingsAndLinksTakeTheAccent() async throws {
        try "# Title\n\n###### Small\n\n[a link](https://example.com)".write(
            to: folder.appending(path: "accent.md"), atomically: true, encoding: .utf8)
        var theme = MarkdownPage.theme()
        theme["--zen-accent"] = "#102030"
        let page = try await open("accent.md", theme: theme)

        for element in ["h1", "h6", "a"] {
            #expect(
                try await value("getComputedStyle(document.querySelector('\(element)')).color", in: page)
                    == "\"rgb(16, 32, 48)\"", "\(element)")
        }
    }

    @Test func fencedCodeWithALanguageTakesSyntaxColorsFromTheTerminalPalette() async throws {
        var theme = MarkdownPage.theme()
        theme["--zen-ansi-5"] = "#102030"
        theme["--zen-ansi-3"] = "#405060"
        let page = try await open(theme: theme)

        let color = { (token: String) in
            "getComputedStyle(document.querySelector('pre code.language-swift .token.\(token)')).color"
        }
        #expect(try await value(color("keyword"), in: page) == "\"rgb(16, 32, 48)\"")
        #expect(try await value(color("number"), in: page) == "\"rgb(64, 80, 96)\"")
        #expect(
            try await value("document.querySelector('pre code.language-swift').textContent", in: page)
                == "\"let answer = 42\\n\"", "highlighting changed the code's text")
    }

    @Test func onlyALoadOfAMarkdownFileCarriesTheRenderer_andHistoryKeepsEachPageAsItWas() async throws {
        try "<h1>plain</h1>".write(to: folder.appending(path: "plain.html"), atomically: true, encoding: .utf8)
        let page = try await open("plain.html")
        #expect(!page.carriesMarkdownRenderer, "a page that is not Markdown carries the renderer")

        page.load(folder.appending(path: "notes.md"))
        #expect(await page.settled(within: 10).error == nil)
        #expect(page.carriesMarkdownRenderer)
        let heading = "document.querySelector('h1')?.textContent"
        #expect(try await value(heading, in: page) == "\"Release notes\"")

        page.goBack()
        #expect(await page.settled(within: 10).error == nil)
        #expect(try await value(heading, in: page) == "\"plain\"")
        page.reload()
        #expect(await page.settled(within: 10).error == nil)
        #expect(!page.carriesMarkdownRenderer)

        page.goForward()
        #expect(await page.settled(within: 10).error == nil)
        #expect(try await value(heading, in: page) == "\"Release notes\"")
        page.reload()
        #expect(await page.settled(within: 10).error == nil)
        #expect(try await value(heading, in: page) == "\"Release notes\"")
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
        let theme = MarkdownPage.theme()

        #expect(read.subtracting(theme.keys).isEmpty, "unset: \(read.subtracting(theme.keys).sorted())")
    }
}
