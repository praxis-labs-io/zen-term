import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageHistoryTests {
    // WebKit cancels a request still in flight when its page enters the back-forward cache, and the page's restore
    // then ends with a cancelled load rather than a finished one.
    @Test func goingForwardToACachedPageWithARequestInFlightSettles() async throws {
        let site = try await LoopbackSite([
            "/docs": .init(status: 200, html: "<title>Docs</title><p>Docs</p>"),
            "/releases": .init(
                status: 200, html: "<title>Releases</title><p>Releases</p><script>fetch('/hangs')</script>"),
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }
        page.load(site.url("/docs"))
        #expect(await page.settled(within: 5).error == nil)
        page.load(site.url("/releases"))
        #expect(await page.settled(within: 5).error == nil)
        page.goBack()
        #expect(await page.settled(within: 5).error == nil)

        page.goForward()
        let load = await page.settled(within: 5)

        #expect(load.error == nil)
        #expect(load.url == site.url("/releases").absoluteString)
        #expect(load.title == "Releases")
    }

    @Test func historyListsTheForwardEntriesFirst_thenThePageShowing_thenTheBackEntries() async throws {
        let site = try await LoopbackSite([
            "/one": .init(status: 200, html: "<title>One</title>"),
            "/two": .init(status: 200, html: "<title>Two</title>"),
            "/three": .init(status: 200, html: "<title>Three</title>"),
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }
        #expect(page.history.isEmpty)
        for path in ["/one", "/two", "/three"] {
            page.load(site.url(path))
            #expect(await page.settled(within: 5).error == nil)
        }
        page.goBack()
        #expect(await page.settled(within: 5).error == nil)

        #expect(page.history.map(\.offset) == [1, 0, -1])
        #expect(page.history.map(\.title) == ["Three", "Two", "One"])
        #expect(page.history.map(\.url) == ["/three", "/two", "/one"].map(site.url))

        page.goToHistoryEntry(try #require(page.history.last).id)
        let load = await page.settled(within: 5)

        #expect(load.title == "One")
        #expect(page.history.map(\.title) == ["Three", "Two", "One"], "going to an entry adds none")
        #expect(page.history.map(\.offset) == [2, 1, 0])
    }
}
