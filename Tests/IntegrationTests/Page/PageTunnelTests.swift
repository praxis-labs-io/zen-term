import Foundation
import Testing
import WebKit
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageTunnelTests {
    @Test func aForwardedRootWithoutASlashLoadsWithoutOpeningItsForwardAgain() async throws {
        let t0 = ContinuousClock.now
        let site = try await LoopbackSite(["/": .init(status: 200, html: "<p>Forwarded root</p>")])
        defer { site.stop() }
        let remote = try #require(URL(string: "http://localhost:3000"))
        let tunnel = FakeTunnel()
        tunnel.destinations[remote] = site.url("")
        print("PROBE tunnel-site \(ContinuousClock.now - t0)")
        let page = page(through: tunnel)
        defer { page.end() }
        print("PROBE tunnel-made \(ContinuousClock.now - t0)")

        page.load(remote)
        print("PROBE tunnel-load \(ContinuousClock.now - t0)")
        let load = await page.settled(within: 5)
        print("PROBE tunnel-settled \(ContinuousClock.now - t0)")
        #expect(load.status == 200)
        #expect(tunnel.opened == [remote])
        #expect(try await page.text(within: 2) == "Forwarded root")
        print("PROBE tunnel-text \(ContinuousClock.now - t0)")
    }

    @Test func aForwardWebKitSpellsDifferentlyLoadsWithoutOpeningItAgain() async throws {
        let site = try await LoopbackSite(["/": .init(status: 200, html: "<p>Forwarded root</p>")])
        defer { site.stop() }
        let remote = try #require(URL(string: "http://localhost:3000/"))
        let tunnel = FakeTunnel()
        tunnel.destinations[remote] = URL(string: "HTTP://127.0.0.1:\(site.url("").port ?? 0)/")!
        let page = page(through: tunnel)
        defer { page.end() }

        page.load(remote)
        let load = await page.settled(within: 5)
        #expect(load.status == 200)
        #expect(tunnel.opened == [remote])
    }

    @Test func aLoopbackNavigationWithNoSourceFrameOpensThroughTheTunnel() async {
        await #expect(processExitsWith: .success) { @MainActor in
            let remote = URL(string: "http://localhost:3000/")!
            let tunnel = FakeTunnel()
            tunnel.destinations[remote] = URL(string: "data:text/html,<p>Forwarded</p>")!
            let page = PageSurface()
            page.tunnel = tunnel
            defer { page.end() }

            let policy = await page.navigationEvents.webView(WKWebView(), decidePolicyFor: SourcelessAction(remote))
            #expect(policy == .cancel)
            _ = await page.settled(within: 5)
            #expect(tunnel.opened == [remote])
        }
    }

    @Test func aSandboxedForwardedPageFollowsALinkOnItsOwnForward() async throws {
        let site = try await LoopbackSite([
            "/": .init(
                status: 200, html: "<p>Start</p>",
                headers: ["Content-Security-Policy": "sandbox allow-scripts"]),
            "/next": .init(status: 200, html: "<p>Next</p>"),
        ])
        defer { site.stop() }
        let remote = try #require(URL(string: "http://localhost:3000/"))
        let tunnel = FakeTunnel()
        tunnel.destinations[remote] = site.url("/")
        let page = page(through: tunnel)
        defer { page.end() }

        page.load(remote)
        _ = await page.settled(within: 5)
        _ = try? await page.evaluate("location.href = '/next'", within: 2)
        #expect(await page.waitForText("Next", within: 4))
        #expect(tunnel.opened == [remote])
    }

    // A navigation the app starts can reach the delegate with no source frame.
    private final class SourcelessAction: WKNavigationAction {
        private let target: URLRequest

        init(_ url: URL) {
            target = URLRequest(url: url)
            super.init()
        }

        override var request: URLRequest { target }
        override var sourceFrame: WKFrameInfo { unsafeBitCast(WKFrameInfo?.none, to: WKFrameInfo.self) }
        override var targetFrame: WKFrameInfo? { nil }
        override var navigationType: WKNavigationType { .other }
    }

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
        func carries(_ url: URL) -> Bool { pages.keys.contains { $0.host() == url.host() && $0.port == url.port } }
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
