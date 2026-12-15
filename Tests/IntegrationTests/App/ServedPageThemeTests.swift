import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ServedPageThemeTests {
    private final class SiteFolders: PageFolderServer {
        let base: URL

        init(base: URL) { self.base = base }

        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL { base }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
        func folder(serving url: URL) -> (folder: URL, base: URL)? { nil }
    }

    private static let html = """
        <meta name="zen-theme" content="base"><p>text</p>
        """

    private func background(of page: PageSurface) async throws -> String {
        try await page.evaluate("return getComputedStyle(document.documentElement).backgroundColor", within: 5)
    }

    @Test func aServedPageFollowsTheTheme_evenBackFromADevServerPageThatTakesNone() async throws {
        let site = try await LoopbackSite([
            "/served/page.html": .init(status: 200, html: Self.html),
            "/dev.html": .init(status: 200, html: Self.html),
        ])
        defer { site.stop() }
        let page = PageSurface(
            folders: SiteFolders(base: site.url("/served/")), markdown: MarkdownPage.renderer,
            baseStylesheet: PageTheme.base)
        defer { page.end() }
        page.theme = ["--zen-background": "#102030"]
        page.load(URL(filePath: "/site/page.html"))
        #expect(await page.settled(within: 2).error == nil)
        #expect(try await background(of: page) == "\"rgb(16, 32, 48)\"")
        _ = try await page.evaluate("window.loadedOnce = true", within: 2)

        page.theme = ["--zen-background": "#405060"]
        #expect(try await background(of: page) == "\"rgb(64, 80, 96)\"")

        page.load(site.url("/dev.html"))
        #expect(await page.settled(within: 2).error == nil)
        #expect(try await background(of: page) == "\"rgba(0, 0, 0, 0)\"")

        page.theme = ["--zen-background": "#708090"]
        page.goBack()
        #expect(await page.settled(within: 2).error == nil)
        #expect(try await background(of: page) == "\"rgb(112, 128, 144)\"")
        #expect(try await page.evaluate("return window.loadedOnce === true", within: 2) == "true", "it reloaded")
    }
}
