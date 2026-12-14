import AppKit
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageFaviconLoadTests {
    @MainActor
    private final class Forward: PageTunnel {
        let machine = "rohan"
        let local: URL
        let remote = URL(string: "http://localhost:3000/")!

        init(to local: URL) { self.local = local }

        func open(_ url: URL) async throws -> URL {
            URL(string: url.path, relativeTo: local)?.absoluteURL ?? local
        }
        func remote(_ url: URL) -> URL { url.port == local.port ? remote : url }
        func carries(_ url: URL) -> Bool { url.port == local.port }
        func close() {}
    }

    @MainActor
    private final class Folders: PageFolderServer {
        let base: URL

        init(servingAt base: URL) { self.base = base }

        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL { base }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
    }

    private static let declaresIcon = #"<link rel="icon" href="/icon.png"><title>App</title><p>App</p>"#

    private func site(icon: String = "/icon.png") async throws -> LoopbackSite {
        try await LoopbackSite([
            "/": .init(status: 200, html: Self.declaresIcon.replacingOccurrences(of: "/icon.png", with: icon)),
            "/settings": .init(status: 200, html: "<title>Settings</title><p>Settings</p>"),
            "/served/index.html": .init(status: 200, html: Self.declaresIcon),
        ])
    }

    private func shown(_ page: PageSurface) async {
        _ = await page.settled(within: 10)
        await page.faviconLookup?.value
    }

    @Test func aSite_findsTheIconItsPageDeclares_andKeepsItAcrossALoadWithinTheSite() async throws {
        let site = try await site()
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/icon.png"): FaviconBytes.png()])
        let page = PageSurface(favicons: PageFavicons(side: 16) { await fetch($0) })
        defer { page.end() }

        page.load(site.url("/"))
        await shown(page)
        let found = page.favicon
        page.load(site.url("/settings"))
        await shown(page)

        #expect(found != nil)
        #expect(page.favicon === found)
        #expect(fetch.urls == [site.url("/icon.png")])
    }

    @Test func aReload_asksASiteWithNoFaviconAgain() async throws {
        let site = try await site()
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([:])
        let page = PageSurface(favicons: PageFavicons(side: 16) { await fetch($0) })
        defer { page.end() }

        page.load(site.url("/settings"))
        await shown(page)
        page.reload()
        await shown(page)

        #expect(page.favicon == nil)
        #expect(fetch.urls == [site.url("/favicon.ico"), site.url("/favicon.ico")])
    }

    @Test func aSecondPaneOnTheSite_fetchesNothing() async throws {
        let site = try await site()
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/icon.png"): FaviconBytes.png()])
        let favicons = PageFavicons(side: 16) { await fetch($0) }
        let first = PageSurface(favicons: favicons)
        let second = PageSurface(favicons: favicons)
        defer {
            first.end()
            second.end()
        }

        first.load(site.url("/"))
        await shown(first)
        second.load(site.url("/settings"))
        await shown(second)

        #expect(second.favicon != nil && second.favicon === first.favicon)
        #expect(fetch.urls == [site.url("/icon.png")])
    }

    @Test func aSiteWithNoUsableFavicon_hasNone_andTellsItsHostNothing() async throws {
        let site = try await site()
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/favicon.ico"): Data("<p>Not Found</p>".utf8)])
        let page = PageSurface(favicons: PageFavicons(side: 16) { await fetch($0) })
        defer { page.end() }

        page.load(site.url("/settings"))
        await shown(page)

        #expect(page.favicon == nil)
        #expect(fetch.urls == [site.url("/favicon.ico")])
    }

    @Test(arguments: ["/icon.png", "http://localhost:3000/icon.png"])
    func aPageOnAnotherMachine_fetchesThroughItsForward_andIsKeptUnderItsMachine(icon: String) async throws {
        let site = try await site(icon: icon)
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/icon.png"): FaviconBytes.png()])
        let favicons = PageFavicons(side: 16) { await fetch($0) }
        let page = PageSurface(favicons: favicons)
        page.tunnel = Forward(to: site.url("/"))
        defer { page.end() }

        try page.load("localhost:3000")
        await shown(page)

        #expect(page.url == URL(string: "http://localhost:3000/"))
        #expect(fetch.urls == [site.url("/icon.png")])
        #expect(page.favicon != nil)
        #expect(favicons.cached(for: "http://localhost:3000 on rohan") === page.favicon)
    }

    @Test func aServedFile_neverFetchesAFavicon_thoughItDeclaresOne() async throws {
        let site = try await site()
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/icon.png"): FaviconBytes.png()])
        let page = PageSurface(
            folders: Folders(servingAt: site.url("/served/")), favicons: PageFavicons(side: 16) { await fetch($0) })
        defer { page.end() }

        page.load(URL(fileURLWithPath: "/work/app/index.html"))
        await shown(page)

        #expect(try await page.text(within: 5) == "App")
        #expect(page.source == URL(fileURLWithPath: "/work/app/index.html"))
        #expect(fetch.urls.isEmpty)
        #expect(page.favicon == nil)
    }
}
