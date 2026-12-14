import Foundation
import PageKit
import Testing
import WebKit
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageTunnelTests {
    @MainActor
    private final class FakeTunnel: PageTunnel {
        let machine: String

        init(machine: String = "rohan") { self.machine = machine }
        var opened: [URL] = []
        var destinations: [URL: URL] = [:]
        private(set) var closed = false
        private var pages: [URL: URL] = [:]

        func open(_ url: URL) async throws -> URL {
            opened.append(url)
            let local = try #require(destinations[url])
            pages[local] = url
            return local
        }

        func remote(_ url: URL) -> URL { pages[url] ?? url }
        func carries(_ url: URL) -> Bool { pages[url] != nil }
        func close() { closed = true }
    }

    private func page(through tunnel: FakeTunnel) -> PageSurface {
        let page = PageSurface()
        page.tunnel = tunnel
        return page
    }

    @Test func cookiesStayInTheirMachinesStoreAndSurviveRestoringAPage() async throws {
        let first = FakeTunnel(machine: "test-\(UUID())")
        let second = FakeTunnel(machine: "test-\(UUID())")
        let pages = [page(through: first), page(through: second), PageSurface()]
        defer {
            for page in pages { page.end() }
        }
        let address = try #require(URL(string: "data:text/html,<p>Store</p>"))
        var stores: [WKWebsiteDataStore] = []
        for page in pages {
            page.load(address)
            _ = await page.settled(within: 5)
            let view = try #require(page.view.subviews.first as? WKWebView)
            stores.append(view.configuration.websiteDataStore)
        }

        let name = "slice6-\(UUID())"
        for (index, store) in stores.enumerated() {
            let cookie = try #require(
                HTTPCookie(properties: [
                    .name: name, .value: String(index), .domain: "page-test.invalid", .path: "/",
                    .expires: Date(timeIntervalSinceNow: 60),
                ]))
            await store.httpCookieStore.setCookie(cookie)
        }
        for (index, store) in stores.enumerated() {
            let cookies = await store.httpCookieStore.allCookies().filter { $0.name == name }
            #expect(cookies.map(\.value) == [String(index)])
            #expect(store.isPersistent)
        }
        #expect(stores[0].identifier != nil && stores[1].identifier != nil)
        #expect(stores[0].identifier != stores[1].identifier)
        #expect(stores[2].identifier == nil)

        let restored = page(through: FakeTunnel(machine: first.machine))
        defer { restored.end() }
        restored.restore(pages[0].sessionState, else: address)
        _ = await restored.settled(within: 5)
        if let view = restored.view.subviews.first as? WKWebView {
            let store = view.configuration.websiteDataStore
            #expect(store.identifier == stores[0].identifier)
            let cookies = await store.httpCookieStore.allCookies().filter { $0.name == name }
            #expect(cookies.map(\.value) == ["0"])
        } else {
            Issue.record("The restored page made no web view.")
        }

        for store in stores {
            for cookie in await store.httpCookieStore.allCookies() where cookie.name == name {
                await store.httpCookieStore.deleteCookie(cookie)
            }
        }
    }

    @Test func aFormNavigationKeepsItsMethodAndBodyThroughTheForward() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        let source = try #require(URL(string: "http://localhost:3000/"))
        let destination = try #require(URL(string: "http://localhost:4000/posted"))
        let site = try await LoopbackSite([
            "/": .init(
                status: 200,
                html: """
                    <form method="post" action="http://localhost:4000/posted">
                      <input name="name" value="preview">
                    </form>
                    """),
            "/posted": .init(status: 200, html: "<p>Posted</p>", method: "POST", body: "name=preview"),
        ])
        defer { site.stop() }
        tunnel.destinations[source] = site.url("/")
        tunnel.destinations[destination] = site.url("/posted")
        page.load(source)
        let load = await page.settled(within: 5)
        #expect(load.error == nil)
        #expect(load.url == source.absoluteString)
        _ = try? await page.evaluate("document.forms[0].submit()", within: 2)
        #expect(await page.waitForText("Posted", within: 4))
        #expect(page.url == destination)
        #expect(tunnel.opened == [source, destination])
        page.end()
        #expect(tunnel.closed)
    }
}
