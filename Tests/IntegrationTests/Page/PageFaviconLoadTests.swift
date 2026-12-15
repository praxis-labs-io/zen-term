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

    @Test func aPageOnAnotherMachine_fetchesThroughItsForward_andIsKeptUnderItsMachine() async throws {
        let site = try await LoopbackSite([
            "/": .init(
                status: 200,
                html: #"<link rel="icon" href="http://localhost:3000/icon.png"><title>App</title><p>App</p>"#)
        ])
        defer { site.stop() }
        let fetch = FaviconBytes.Fetch([site.url("/icon.png"): FaviconBytes.png()])
        let favicons = PageFavicons(side: 16) { await fetch($0) }
        let page = PageSurface(favicons: favicons)
        page.tunnel = Forward(to: site.url("/"))
        defer { page.end() }

        try page.load("localhost:3000")
        _ = await page.settled(within: 10)
        await page.faviconFinder.lookup?.value

        #expect(page.url == URL(string: "http://localhost:3000/"))
        #expect(fetch.urls == [site.url("/icon.png")])
        #expect(page.favicon != nil)
        #expect(favicons.cached(for: "http://localhost:3000 on rohan") === page.favicon)
    }
}
