import AppKit
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageFaviconsTests {
    private let page = URL(string: "https://example.com/docs")!
    private let ico = URL(string: "https://example.com/favicon.ico")!
    private let linked = URL(string: "https://example.com/icon.png")!

    private func favicons(_ fetch: FaviconBytes.Fetch) -> PageFavicons {
        PageFavicons(side: 16) { await fetch($0) }
    }

    private func link(_ url: URL) -> PageIconLink { PageIconLink(rel: "icon", url: url) }

    @Test func aSiteIsNamedByItsOrigin_andALoopbackSiteByItsMachineToo() {
        let site = { (url: String, machine: String?) in
            PageFavicons.site(of: URL(string: url)!, showing: nil, on: machine)
        }
        #expect(site("https://Example.com/docs/start?x=1#top", nil) == "https://example.com")
        #expect(site("http://localhost:3000/projects", nil) == "http://localhost:3000")
        #expect(site("http://localhost:3000/projects", "rohan") == "http://localhost:3000 on rohan")
        #expect(site("https://example.com/", "rohan") == "https://example.com")
    }

    @Test func aFile_andAPageNotLoadedOverHTTP_haveNoSite() {
        let served = URL(string: "http://127.0.0.1:4100/token/index.html")!
        let file = URL(fileURLWithPath: "/work/app/index.html")
        #expect(PageFavicons.site(of: served, showing: file, on: nil) == nil)
        #expect(PageFavicons.site(of: file, showing: file, on: nil) == nil)
        #expect(PageFavicons.site(of: URL(string: "about:blank")!, showing: nil, on: nil) == nil)
        #expect(PageFavicons.site(of: URL(string: "data:text/html,hi")!, showing: nil, on: nil) == nil)
    }

    @Test func theFirstCandidateThatDecodes_isTheFavicon_atTheChipsSize() async {
        let fetch = FaviconBytes.Fetch([ico: FaviconBytes.ico()])
        let favicons = favicons(fetch)
        let icon = await favicons.icon(for: "site", at: page) { [link(linked)] }
        #expect(fetch.urls == [linked, ico])
        #expect(icon?.size == NSSize(width: 16, height: 16))
        #expect(favicons.cached(for: "site") === icon)
    }

    @Test func aLinkedIconThatIsNoImage_fallsBackToFaviconIco() async {
        let fetch = FaviconBytes.Fetch([linked: Data("<html>Not Found</html>".utf8), ico: FaviconBytes.png()])
        let icon = await favicons(fetch).icon(for: "site", at: page) { [link(linked)] }
        #expect(fetch.urls == [linked, ico])
        #expect(icon != nil)
    }

    @Test func aSecondAsk_forTheSite_fetchesNothing_andReadsNoLinks() async {
        let fetch = FaviconBytes.Fetch([linked: FaviconBytes.png()])
        let favicons = favicons(fetch)
        let first = await favicons.icon(for: "site", at: page) { [link(linked)] }
        var readLinks = false
        let second = await favicons.icon(for: "site", at: URL(string: "https://example.com/other")!) {
            readLinks = true
            return []
        }
        #expect(fetch.urls == [linked])
        #expect(first != nil && second === first)
        #expect(!readLinks)
    }

    @Test func aSiteWithNoUsableFavicon_isNotFetchedAgain() async {
        let fetch = FaviconBytes.Fetch([:])
        let favicons = favicons(fetch)
        #expect(await favicons.icon(for: "site", at: page) { [] } == nil)
        #expect(await favicons.icon(for: "site", at: page) { [] } == nil)
        #expect(fetch.urls == [ico])
        #expect(favicons.cached(for: "site") == nil)
    }

    @Test func aForgottenMiss_isFetchedAgain() async {
        let fetch = FaviconBytes.Fetch([:])
        let favicons = favicons(fetch)
        #expect(await favicons.icon(for: "site", at: page) { [] } == nil)
        favicons.forgetMiss(for: "site")
        #expect(await favicons.icon(for: "site", at: page) { [] } == nil)
        #expect(fetch.urls == [ico, ico])
    }

    @Test func aLookupWhosePageClosed_doesNotCacheAMiss() async {
        let fetch = FaviconBytes.Fetch([ico: FaviconBytes.png()])
        let favicons = favicons(fetch)
        let abandoned = await favicons.icon(
            for: "site", at: page, isCurrent: { false }, resolve: { _ in nil }, links: { [] })
        let active = await favicons.icon(for: "site", at: page) { [] }

        #expect(abandoned == nil)
        #expect(active != nil)
        #expect(fetch.urls == [ico])
    }

    @Test func anAbsoluteRedirectUsesThePagesForward() async throws {
        let remote = URL(string: "http://localhost:3000/icon.svg")!
        let local = try await LoopbackSite([
            "/favicon.ico": .init(status: 302, html: "", headers: ["Location": remote.absoluteString]),
            "/icon.svg": .init(status: 200, html: String(decoding: FaviconBytes.svg, as: UTF8.self)),
        ])
        defer { local.stop() }
        let favicons = PageFavicons(side: 16)
        let icon = await favicons.icon(
            for: "remote", at: local.url("/"), resolve: { $0 == remote ? local.url("/icon.svg") : $0 }, links: { [] })

        #expect(icon != nil)
    }

    @Test func forgettingAMiss_keepsAFaviconAlreadyFound() async {
        let fetch = FaviconBytes.Fetch([ico: FaviconBytes.png()])
        let favicons = favicons(fetch)
        let first = await favicons.icon(for: "site", at: page) { [] }
        favicons.forgetMiss(for: "site")
        let second = await favicons.icon(for: "site", at: page) { [] }
        #expect(first != nil && second === first)
        #expect(fetch.urls == [ico])
    }

    @Test func twoPagesAskingAtOnce_shareOneFetch() async {
        let fetch = FaviconBytes.Fetch([ico: FaviconBytes.png()])
        let favicons = favicons(fetch)
        async let first = favicons.icon(for: "site", at: page) { [] }
        async let second = favicons.icon(for: "site", at: page) { [] }
        let icons = await [first, second]
        #expect(fetch.urls == [ico])
        #expect(icons[0] != nil && icons[0] === icons[1])
    }

    @Test func anotherSite_fetchesItsOwn() async {
        let fetch = FaviconBytes.Fetch([ico: FaviconBytes.png()])
        let favicons = favicons(fetch)
        _ = await favicons.icon(for: "one", at: page) { [] }
        _ = await favicons.icon(for: "two", at: page) { [] }
        #expect(fetch.urls == [ico, ico])
    }

    @Test func decodesPNG_ICO_andSVG_toTheChipsPixels() {
        let files = [("png", FaviconBytes.png(side: 64)), ("ico", FaviconBytes.ico()), ("svg", FaviconBytes.svg)]
        for (name, data) in files {
            let icon = PageFavicons.decode(data, pixels: 32)
            #expect(icon?.width == 32 && icon?.height == 32, "\(name)")
            #expect(icon.map(alpha(atCenterOf:)) == 255, "\(name)")
        }
    }

    @Test func bytesThatAreNoImage_decodeToNothing() {
        #expect(PageFavicons.decode(Data("<html><body>Not Found</body></html>".utf8), pixels: 32) == nil)
        #expect(PageFavicons.decode(Data(), pixels: 32) == nil)
    }

    @Test func aWideIcon_keepsItsShape_insideTheSquare() throws {
        let icon = try #require(PageFavicons.decode(FaviconBytes.png(side: 16, wide: 32), pixels: 32))
        #expect(alpha(atCenterOf: icon) == 255)
        #expect(alpha(of: icon, x: 16, y: 2) == 0)
    }

    private func alpha(atCenterOf icon: CGImage) -> Int { alpha(of: icon, x: icon.width / 2, y: icon.height / 2) }

    private func alpha(of icon: CGImage, x: Int, y: Int) -> Int {
        Int((NSBitmapImageRep(cgImage: icon).colorAt(x: x, y: y)?.alphaComponent ?? -1) * 255)
    }
}
