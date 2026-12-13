import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageIconLinkTests {
    private let page = URL(string: "https://example.com/docs/start?tab=1")!
    private let fallback = "https://example.com/favicon.ico"

    private func link(_ rel: String, _ path: String, sizes: String = "", type: String = "") -> PageIconLink {
        PageIconLink(rel: rel, url: URL(string: path, relativeTo: page)!.absoluteURL, sizes: sizes, type: type)
    }

    private func candidates(_ links: [PageIconLink], pixels: Int = 32) -> [String] {
        PageIconLink.candidates(among: links, at: page, pixels: pixels).map(\.absoluteString)
    }

    @Test func aPageWithNoIconLink_triesFaviconIcoAtItsOrigin() {
        #expect(candidates([]) == [fallback])
        #expect(candidates([link("stylesheet", "/site.css"), link("mask-icon", "/mask.svg")]) == [fallback])
    }

    @Test func anIconLink_comesBeforeFaviconIco() {
        #expect(candidates([link("icon", "/icon.png")]) == ["https://example.com/icon.png", fallback])
        #expect(candidates([link("Shortcut Icon", "/old.ico")]) == ["https://example.com/old.ico", fallback])
    }

    @Test func aLinkToFaviconIco_isTriedOnce() {
        #expect(candidates([link("icon", "/favicon.ico")]) == [fallback])
    }

    @Test func theSmallestIconThatFillsTheChip_comesFirst_thenTheLargestThatFallsShort() {
        let links = [
            link("icon", "/16.png", sizes: "16x16"),
            link("icon", "/192.png", sizes: "192x192"),
            link("icon", "/48.png", sizes: "48X48"),
            link("icon", "/24.png", sizes: "24x24"),
        ]
        #expect(
            candidates(links).dropLast() == [
                "https://example.com/48.png", "https://example.com/192.png", "https://example.com/24.png",
                "https://example.com/16.png",
            ])
    }

    @Test func aScalableIcon_comesBeforeEverySizedOne() {
        let sized = link("icon", "/32.png", sizes: "32x32")
        #expect(candidates([sized, link("icon", "/a.svg")]).first == "https://example.com/a.svg")
        #expect(candidates([sized, link("icon", "/b", type: "image/svg+xml")]).first == "https://example.com/b")
        #expect(candidates([sized, link("icon", "/c", sizes: "any")]).first == "https://example.com/c")
    }

    @Test func malformedDimensionsAreTreatedAsUnsized() {
        let links = [
            link("icon", "/negative.png", sizes: "\(Int.min)x32"),
            link("icon", "/zero.png", sizes: "32x0"),
            link("icon", "/missing.png", sizes: "32x"),
            link("icon", "/fits.png", sizes: "32x32"),
        ]
        #expect(
            candidates(links).dropLast() == [
                "https://example.com/fits.png", "https://example.com/negative.png",
                "https://example.com/zero.png", "https://example.com/missing.png",
            ])
    }

    @Test func anIconFileHoldingSeveralSizes_countsAsTheOneThatFits() {
        let links = [link("icon", "/64.png", sizes: "64x64"), link("icon", "/multi.ico", sizes: "16x16 32x32 48x48")]
        #expect(candidates(links).first == "https://example.com/multi.ico")
    }

    @Test func anUnsizedIcon_comesAfterOneThatFills_andBeforeOneThatFallsShort() {
        let links = [
            link("icon", "/16.png", sizes: "16x16"), link("apple-touch-icon", "/touch.png"),
            link("icon", "/plain.png"), link("icon", "/64.png", sizes: "64x64"),
        ]
        #expect(
            candidates(links).dropLast() == [
                "https://example.com/64.png", "https://example.com/plain.png", "https://example.com/touch.png",
                "https://example.com/16.png",
            ])
    }

    @Test func aSizedAppleTouchIcon_isChosenBySizeLikeAnIcon() {
        let links = [link("icon", "/16.png", sizes: "16x16"), link("apple-touch-icon", "/180.png", sizes: "180x180")]
        #expect(candidates(links).first == "https://example.com/180.png")
    }

    @Test func iconsOfOneFit_keepTheirDocumentOrder() {
        #expect(
            candidates([link("icon", "/b.png"), link("icon", "/a.png")]).dropLast()
                == ["https://example.com/b.png", "https://example.com/a.png"])
    }

    @Test func anInlineIconIsACandidate_andOneOnDiskIsNot() {
        let inline = PageIconLink(rel: "icon", url: URL(string: "data:image/png;base64,AAAA")!)
        let onDisk = PageIconLink(rel: "icon", url: URL(fileURLWithPath: "/etc/icon.png"))
        #expect(candidates([onDisk, inline]) == ["data:image/png;base64,AAAA", fallback])
    }

    @Test func faviconIco_keepsThePagesPort() {
        let local = URL(string: "http://127.0.0.1:53412/projects/7")!
        #expect(
            PageIconLink.candidates(among: [], at: local, pixels: 32).map(\.absoluteString)
                == ["http://127.0.0.1:53412/favicon.ico"])
    }
}
