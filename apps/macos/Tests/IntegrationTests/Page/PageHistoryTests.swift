import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageHistoryTests {
    @Test func navigationKeepsHistoryStatusAndDocumentContentTogether() async throws {
        let site = try await site()
        defer { site.stop() }
        let iconURL = site.url("/icon.png")
        let fetch = FaviconBytes.Fetch([iconURL: FaviconBytes.png()])
        var page: PageSurface? = PageSurface(favicons: PageFavicons(side: 16) { await fetch($0) })
        defer { page?.end() }
        try await checkNavigation(on: try #require(page), at: site, fetch: fetch)
        try await checkPendingEvaluation(&page)
    }

    private func site() async throws -> LoopbackSite {
        try await LoopbackSite([
            "/one": .init(
                status: 200,
                html: """
                    <title>One</title><link rel="icon" href="/icon.png"><p>Hello</p><p hidden>Secret</p>
                    <script>var answer = 7</script>
                    """),
            "/two": .init(status: 404, html: "<title>Two</title><p>Not found</p>"),
            "/three": .init(
                status: 200,
                html: """
                    <title>Three</title>
                    <a href="/one"> First
                        page </a>
                    <a href="/hidden" style="visibility:hidden">Hidden</a>
                    <a href="/two">Second</a>
                    """),
            "/login": .init(status: 200, html: "<script>location = 'zenterm-test://callback?code=42'</script>"),
        ])
    }

    private func checkNavigation(on page: PageSurface, at site: LoopbackSite, fetch: FaviconBytes.Fetch) async throws {
        #expect(page.history.isEmpty)
        try page.load(site.url("/one").absoluteString)
        let initial = await page.settled(within: 5)
        #expect(initial.error == nil)
        #expect(initial.url == site.url("/one").absoluteString)
        #expect(initial.title == "One")
        #expect(initial.status == 200)
        await page.faviconFinder.lookup?.value
        let foundIcon = try #require(page.favicon)
        await #expect(throws: PageScriptError.timedOut(0)) {
            try await page.evaluate("return new Promise(() => {})", within: 0)
        }
        #expect(try await page.text(within: 5) == "Hello")
        #expect(
            try await page.evaluate("return { a: [answer, null, true] }", within: 5) == #"{"a":[7,null,true]}"#)
        #expect(try await page.evaluate("return await Promise.resolve(answer + 1)", within: 5) == "8")
        #expect(try await page.evaluate("document.body.dataset.checked = 'yes'", within: 5) == "null")
        await #expect(throws: PageScriptError.threw("Error: bad")) {
            try await page.evaluate("throw new Error('bad')", within: 5)
        }
        await #expect(throws: PageScriptError.unencodable("it is a function.")) {
            try await page.evaluate("return () => 1", within: 5)
        }

        page.load(site.url("/two"))
        #expect(await page.settled(within: 5).status == 404)
        await page.faviconFinder.lookup?.value
        #expect(page.favicon === foundIcon)
        #expect(fetch.urls == [site.url("/icon.png")])
        page.load(site.url("/three"))
        #expect(await page.settled(within: 5).status == 200)
        let links = try await page.links(within: 5)
        #expect(links.map(\.text) == ["First page", "Second"])
        #expect(links.map(\.url) == ["/one", "/two"].map { site.url($0).absoluteString })
        #expect(page.canGoBack && !page.canGoForward)

        page.goBack()
        #expect(await page.settled(within: 5).status == 404)
        #expect(page.history.map(\.offset) == [1, 0, -1])
        #expect(page.history.map(\.title) == ["Three", "Two", "One"])
        #expect(page.history.map(\.url) == ["/three", "/two", "/one"].map(site.url))
        let first = try #require(page.history.last).id
        page.goForward()
        #expect(await page.settled(within: 5).title == "Three")
        page.reload()
        #expect(await page.settled(within: 5).status == 200)
        page.goToHistoryEntry(first)
        #expect(await page.settled(within: 5).title == "One")
        #expect(page.history.map(\.offset) == [2, 1, 0])

        _ = try await page.evaluate("history.pushState({}, '', '/callback')", within: 5)
        #expect(await page.visits.wait(containing: "/callback", within: 5) == .reached(site.url("/callback")))
        page.load(site.url("/login"))
        let callback = try #require(URL(string: "zenterm-test://callback?code=42"))
        #expect(await page.visits.wait(containing: "zenterm-test://callback", within: 5) == .reached(callback))
    }

    private func checkPendingEvaluation(_ page: inout PageSurface?) async throws {
        weak var released: PageSurface?
        released = page
        let eval = Task { [showing = try #require(page)] in
            try await showing.evaluate(
                "console.warn('script started'); return await new Promise(() => {});", within: 5)
        }
        await waitUntil("the script to start") {
            released?.console.entries.contains { $0.text == "script started" } == true
        }
        page?.end()
        page = nil

        await #expect(throws: PageScriptError.replaced) { try await eval.value }
        await waitUntil("the closed page to release") { released == nil }
    }
}
