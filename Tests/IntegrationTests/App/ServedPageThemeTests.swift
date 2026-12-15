import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class ServedPageThemeTests {
    private final class SiteFolders: PageFolderServer {
        let base: URL

        init(base: URL) { self.base = base }

        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL { base }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
        func folder(serving url: URL) -> (folder: URL, base: URL)? {
            url.absoluteString.hasPrefix(base.absoluteString) ? (URL(filePath: "/served/"), base) : nil
        }
    }

    private static let variablesPage = """
        <style>body { background: var(--zen-background); }</style><p>variables</p>
        <script>document.adoptedStyleSheets = [];</script>
        """
    private static let basePage = """
        <meta name="zen-theme" content="base"><h1>Title</h1><p>text</p><button>Go</button>
        <table><tr><td>cell</td></tr></table><code>code</code>
        """

    private let site: LoopbackSite
    private var pages: [PageSurface] = []

    init() async throws {
        site = try await LoopbackSite([
            "/served/variables.html": .init(status: 200, html: Self.variablesPage),
            "/served/base.html": .init(status: 200, html: Self.basePage),
            "/dev.html": .init(status: 200, html: Self.basePage),
            "/notes.md": .init(status: 200, html: Self.basePage),
        ])
    }

    isolated deinit {
        for page in pages { page.end() }
        site.stop()
    }

    private func page() -> PageSurface {
        let page = PageSurface(
            folders: SiteFolders(base: site.url("/served/")), markdown: MarkdownPage.renderer,
            baseStylesheet: PageTheme.base)
        page.theme = PageTheme.variables()
        pages.append(page)
        return page
    }

    private func open(_ file: String, in page: PageSurface) async {
        page.load(FileManager.default.temporaryDirectory.appending(path: "ServedPageThemeTests/\(file)"))
        #expect(await page.settled(within: 5).error == nil)
    }

    private func style(_ selector: String, _ property: String, in page: PageSurface) async throws -> String {
        try await page.evaluate(
            "return getComputedStyle(document.querySelector('\(selector)')).\(property)", within: 5)
    }

    private static func rgb(_ hex: String) -> String {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return "\"rgb(\(value >> 16 & 255), \(value >> 8 & 255), \(value & 255))\""
    }

    @Test func aServedPageReadsTheThemeVariables_andFollowsAThemeChangeWithoutAReload() async throws {
        let page = page()
        var theme = PageTheme.variables()
        theme["--zen-background"] = "#102030"
        page.theme = theme
        await open("variables.html", in: page)
        #expect(try await style("body", "backgroundColor", in: page) == Self.rgb("#102030"))
        _ = try await page.evaluate("window.loadedOnce = true", within: 5)

        theme["--zen-background"] = "#405060"
        page.theme = theme

        await waitUntil("the page to take the new background") {
            try await self.style("body", "backgroundColor", in: page) == Self.rgb("#405060")
        }
        #expect(try await page.evaluate("return window.loadedOnce === true", within: 5) == "true")

        page.load(site.url("/dev.html"))
        #expect(await page.settled(within: 5).error == nil)
        theme["--zen-background"] = "#708090"
        page.theme = theme
        page.goBack()

        await waitUntil("the page Back restores to take the theme set while it was away") {
            try await self.style("body", "backgroundColor", in: page) == Self.rgb("#708090")
        }
        #expect(try await page.evaluate("return window.loadedOnce === true", within: 5) == "true")
    }

    @Test func aServedPageThatAsksForTheBaseIsStyled_andADevServerPageGetsNoVariables() async throws {
        let page = page()
        let theme = PageTheme.variables()
        let radius = try #require(theme["--zen-radius-control"].flatMap { Double($0.dropLast(2)) })
        let controlRadius = "\"\(radius.formatted(.number.grouping(.never)))px\""
        await open("base.html", in: page)

        #expect(try await style("button", "borderRadius", in: page) == controlRadius)

        page.load(site.url("/dev.html"))
        #expect(await page.settled(within: 5).error == nil)
        let variable = "getComputedStyle(document.documentElement).getPropertyValue('--zen-background')"
        #expect(try await page.evaluate("return \(variable)", within: 5) == "\"\"")
        #expect(try await style("button", "borderRadius", in: page) != controlRadius)

        page.load(site.url("/notes.md"))
        #expect(await page.settled(within: 5).error == nil)
        #expect(
            try await page.evaluate("return \(variable)", within: 5) == "\"\"",
            "a site's HTML at a .md path took the theme")
    }

    @Test func aLinkToAnotherFoldersServedPageTakesTheTheme() async throws {
        let page = page()
        page.load(site.url("/dev.html"))
        #expect(await page.settled(within: 5).error == nil)

        _ = try await page.evaluate("location.href = '\(site.url("/served/variables.html"))'", within: 5)

        let background = try #require(PageTheme.variables()["--zen-background"])
        await waitUntil("the linked page to take the theme") {
            try await self.style("body", "backgroundColor", in: page) == Self.rgb(background)
        }
    }
}
