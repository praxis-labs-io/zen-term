import Foundation
import PageKit
import Testing
import WebKit
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageTunnelTests {
    @Test func aForwardedRootWithoutASlashLoadsWithoutOpeningItsForwardAgain() async throws {
        let site = try await LoopbackSite(["/": .init(status: 200, html: "<p>Forwarded root</p>")])
        defer { site.stop() }
        let remote = try #require(URL(string: "http://localhost:3000"))
        let tunnel = FakeTunnel()
        tunnel.destinations[remote] = site.url("")
        let page = page(through: tunnel)
        defer { page.end() }

        page.load(remote)
        let load = await page.settled(within: 5)
        #expect(load.status == 200)
        #expect(tunnel.opened == [remote])
        #expect(try await page.text(within: 2) == "Forwarded root")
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
            let page = PageSurface()
            page.tunnel = tunnel
            defer { page.end() }

            let policy = await page.webView(WKWebView(), decidePolicyFor: SourcelessAction(remote))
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
        tunnel.otherForward = site.url("/next")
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

        init(machine: String = "rohan") {
            self.machine = machine
        }
        var opened: [URL] = []
        var refusal: String?
        var pauseOpen: (() async -> Void)?
        var otherForward: URL?
        var destinations: [URL: URL] = [:]
        var closed = false
        private var pages: [URL: URL] = [:]

        func open(_ url: URL) async throws -> URL {
            opened.append(url)
            await pauseOpen?()
            if let refusal { throw Refusal(errorDescription: refusal) }
            if let local = destinations[url] {
                pages[local] = url
                return local
            }
            let html = "<html><title>\(url.port ?? 0)</title><body>Through \(url.absoluteString)</body></html>"
            let local = URL(
                string: "data:text/html," + html.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!
            pages[local] = url
            return local
        }

        func remote(_ url: URL) -> URL { pages[url] ?? url }
        func carries(_ url: URL) -> Bool { pages[url] != nil || url == otherForward }
        func close() { closed = true }

        struct Refusal: LocalizedError {
            let errorDescription: String?
        }
    }

    @MainActor
    private final class FakeFolders: PageFolderServer {
        var served: [(folder: URL, machine: String?)] = []

        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL {
            served.append((folder, machine))
            return URL(string: "http://127.0.0.1:4100/token/")!
        }

        func keep(_ folders: Set<URL>, for page: ServedPage) {}
    }

    private func page(through tunnel: FakeTunnel, folders: PageFolderServer? = nil) -> PageSurface {
        let page = PageSurface(folders: folders)
        page.tunnel = tunnel
        return page
    }

    @Test func aLoopbackAddressLoadsThroughTheTunnelAndReportsTheMachinesURL() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        try page.load("localhost:3000")
        let load = await page.settled(within: 10)
        #expect(load.error == nil)
        #expect(tunnel.opened == [URL(string: "http://localhost:3000")!])
        #expect(load.url == "http://localhost:3000")
        #expect(try await page.text(within: 5) == "Through http://localhost:3000")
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

    @Test func anAddressOffLoopbackSkipsTheTunnel() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        page.load(URL(string: "data:text/html,<p>Here</p>")!)
        _ = await page.settled(within: 10)
        #expect(tunnel.opened.isEmpty)
    }

    @Test func aPageThatGoesToAnotherLoopbackPortOpensItThroughTheTunnel() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        try page.load("localhost:3000")
        _ = await page.settled(within: 10)
        tunnel.otherForward = URL(string: "http://localhost:4000/next")
        _ = try? await page.evaluate("location.href = 'http://localhost:4000/next'", within: 5)
        #expect(await page.waitForText("Through http://localhost:4000/next", within: 10))
        #expect(tunnel.opened.last == URL(string: "http://localhost:4000/next")!)
        #expect(page.url == URL(string: "http://localhost:4000/next")!)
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
        _ = await page.settled(within: 5)
        _ = try? await page.evaluate("document.forms[0].submit()", within: 2)
        #expect(await page.waitForText("Posted", within: 4))
        #expect(page.url == destination)
    }

    @Test func restoringARemotePageUsesItsMachineAddressInsteadOfASavedForward() async throws {
        let site = try await LoopbackSite(["/": .init(status: 200, html: "<p>Loaded</p>")])
        defer { site.stop() }
        let machineURL = try #require(URL(string: "http://localhost:3000/"))
        let first = FakeTunnel()
        first.destinations[machineURL] = site.url("/")
        let original = page(through: first)
        defer { original.end() }
        original.load(machineURL)
        _ = await original.settled(within: 5)
        let view = try #require(original.view.subviews.first as? WKWebView)
        let legacyState = try #require(view.interactionState as? Data)
        #expect(original.sessionState == nil)

        let second = FakeTunnel()
        let restored = page(through: second)
        defer { restored.end() }
        restored.restore(legacyState, else: machineURL)
        let load = await restored.settled(within: 5)
        #expect(second.opened == [machineURL])
        #expect(load.url == machineURL.absoluteString)
    }

    @Test func goingBackCancelsAPendingTunnelLoad() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        let first = try #require(URL(string: "data:text/html,<p>First</p>"))
        let second = try #require(URL(string: "data:text/html,<p>Second</p>"))
        page.load(first)
        _ = await page.settled(within: 5)
        page.load(second)
        _ = await page.settled(within: 5)

        let (held, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        tunnel.pauseOpen = {
            for await _ in held { return }
        }
        try page.load("localhost:3000")
        await waitUntil("the forward starts") { !tunnel.opened.isEmpty }
        #expect(page.goBack())
        let back = await page.settled(within: 1)
        #expect(back.error == nil)
        #expect(back.url == first.absoluteString)
    }

    @Test func aReloadOpensTheTunnelAgain() async throws {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        defer { page.end() }
        try page.load("localhost:3000")
        _ = await page.settled(within: 10)
        page.reload()
        _ = await page.settled(within: 10)
        #expect(tunnel.opened.count == 2)
    }

    @Test func aTunnelThatRefusesFailsTheLoadWithItsReason() async throws {
        let tunnel = FakeTunnel()
        tunnel.refusal = "rohan is reached through a command, which has no shared ssh login to carry a forward"
        let page = page(through: tunnel)
        defer { page.end() }
        try page.load("localhost:3000")
        let load = await page.settled(within: 10)
        #expect(load.error == tunnel.refusal)
    }

    @Test func endingThePageClosesItsTunnel() {
        let tunnel = FakeTunnel()
        let page = page(through: tunnel)
        page.end()
        #expect(tunnel.closed)
    }

    @Test func aFileOnTheMachineIsServedThereAndLoadsThroughTheTunnel() async throws {
        let tunnel = FakeTunnel()
        let folders = FakeFolders()
        let page = page(through: tunnel, folders: folders)
        defer { page.end() }
        try page.load("/home/drew/site/index.html")
        let load = await page.settled(within: 10)
        #expect(load.error == nil)
        #expect(folders.served.map(\.folder) == [URL(fileURLWithPath: "/home/drew/site/")])
        #expect(folders.served.map(\.machine) == ["rohan"])
        #expect(tunnel.opened == [URL(string: "http://127.0.0.1:4100/token/index.html")!])
        #expect(page.url == URL(string: "http://127.0.0.1:4100/token/index.html")!)
        #expect(page.source == URL(fileURLWithPath: "/home/drew/site/index.html"))
    }

    @Test func aFileReloadThroughAReopenedTunnelRestoresScrollBeforeSlowResourcesFinish() async throws {
        let first = try await LoopbackSite([
            "/": .init(status: 200, html: #"<body style="height: 5000px">Before</body>"#)
        ])
        defer { first.stop() }
        let second = try await LoopbackSite([
            "/": .init(status: 200, html: #"<body style="height: 5000px">After<img src="/held"></body>"#)
        ])
        defer { second.stop() }
        let tunnel = FakeTunnel()
        let address = try #require(URL(string: "http://127.0.0.1:4100/token/index.html"))
        tunnel.destinations[address] = first.url("/")
        let page = page(through: tunnel, folders: FakeFolders())
        defer { page.end() }
        page.view.setFrameSize(.init(width: 600, height: 400))
        try page.load("/home/drew/site/index.html")
        #expect(await page.settled(within: 5).error == nil)
        let folder = try #require(page.servedFolders.keys.first)

        _ = try await page.evaluate("history.scrollRestoration = 'manual'; scrollTo(0, 1200)", within: 5)
        tunnel.destinations[address] = second.url("/")
        page.servedFolderChanged(folder)

        await waitUntil("the new document to restore its scroll while the image is loading") {
            try await page.evaluate("return [document.body?.firstChild?.textContent, scrollY]", within: 2)
                == #"["After",1200]"#
        }
        #expect(page.isLoading)
        #expect(tunnel.opened == [address, address])
        #expect(page.url == address)

        _ = try await page.evaluate("scrollTo(0, 1700)", within: 5)
        second.stop()
        #expect(await page.settled(within: 5).error == nil)
        #expect(try await page.evaluate("return scrollY", within: 5) == "1700")
    }

    @Test func anotherFileReloadKeepsTheOffsetUntilTheNewDocumentCanReachIt() async throws {
        let site = try await LoopbackSite([
            "/before": .init(status: 200, html: #"<body style="height: 5000px">Before</body>"#),
            "/waiting": .init(status: 200, html: #"Waiting<img src="/held">"#),
            "/after": .init(status: 200, html: #"After<img src="/held">"#),
        ])
        defer { site.stop() }
        let tunnel = FakeTunnel()
        let address = try #require(URL(string: "http://127.0.0.1:4100/token/index.html"))
        tunnel.destinations[address] = site.url("/before")
        let page = page(through: tunnel, folders: FakeFolders())
        defer { page.end() }
        page.view.setFrameSize(.init(width: 600, height: 400))
        try page.load("/home/drew/site/index.html")
        #expect(await page.settled(within: 5).error == nil)
        let folder = try #require(page.servedFolders.keys.first)

        _ = try await page.evaluate("scrollTo(0, 1200)", within: 5)
        tunnel.destinations[address] = site.url("/waiting")
        page.servedFolderChanged(folder)
        await waitUntil("the first reload to show a short document") {
            try await page.evaluate("return [document.body?.firstChild?.textContent, scrollY]", within: 2)
                == #"["Waiting",0]"#
        }

        tunnel.destinations[address] = site.url("/after")
        page.servedFolderChanged(folder)
        await waitUntil("the second reload to show a short document") {
            try await page.evaluate("return [document.body?.firstChild?.textContent, scrollY]", within: 2)
                == #"["After",0]"#
        }
        _ = try await page.evaluate("document.body.style.height = '5000px'", within: 5)
        site.stop()
        #expect(await page.settled(within: 5).error == nil)
        #expect(tunnel.opened == [address, address, address])
        await waitUntil("both reloads to keep the scroll offset") {
            try await page.evaluate("return scrollY", within: 2) == "1200"
        }
    }
}
