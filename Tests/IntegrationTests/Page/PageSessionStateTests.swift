import AppKit
import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageSessionStateTests {
    private static let tall = "<body style=\"height: 5000px\"><p>Top</p></body>"

    @Test func aServedPathCannotMoveAboveItsRegisteredFolder() throws {
        let folder = URL(fileURLWithPath: "/tmp/site", isDirectory: true)
        let base = try #require(URL(string: "http://127.0.0.1:4000/site/"))
        let outside = try #require(URL(string: base.absoluteString + "sub%2f%2e%2e%2f%2e%2e%2foutside.html"))
        let inside = try #require(URL(string: base.absoluteString + "sub/inside.html"))

        #expect(PageSurface.file(at: outside, under: base, in: folder) == nil)
        #expect(PageSurface.file(at: inside, under: base, in: folder) == folder.appending(path: "sub/inside.html"))
    }

    @Test func aRestoredStateComesBackToItsPageScrollAndBackList() async throws {
        let fixture = try await PageFixture("<p>First</p>", files: ["second.html": Self.tall])
        defer { fixture.end() }
        let page = fixture.page
        page.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        page.load(fixture.folder.appending(path: "second.html"))
        #expect(await page.settled(within: 10).error == nil)
        _ = try await page.evaluate("scrollTo(0, 1200)", within: 5)
        let top = page.sessionState
        await waitUntil("WebKit to record the scroll") { page.sessionState != top }
        let state = try #require(page.sessionState)

        let restored = PageSurface()
        defer { restored.end() }
        restored.view.frame = page.view.frame
        var refused = false
        restored.restore(state, else: fixture.folder.appending(path: "index.html")) { refused = true }
        #expect(restored.sessionState == state, "a page with no web view lost the state it was given")
        #expect(await restored.settled(within: 10).error == nil)
        #expect(!refused)

        #expect(restored.url?.lastPathComponent == "second.html")
        #expect(restored.canGoBack)
        await waitUntil("the scroll to come back") {
            (try? await restored.evaluate("return scrollY", within: 5)) == "1200"
        }
    }

    @Test func backRestoresHistoryBeforeMoving() async throws {
        let fixture = try await PageFixture("<p>First</p>", files: ["second.html": "<p>Second</p>"])
        defer { fixture.end() }
        let second = fixture.folder.appending(path: "second.html")
        fixture.page.load(second)
        #expect(await fixture.page.settled(within: 10).error == nil)
        let state = try #require(fixture.page.sessionState)
        let restored = PageSurface()
        defer { restored.end() }
        restored.restore(state, else: second)

        #expect(restored.goBack())
        #expect(await restored.settled(within: 10).error == nil)
        #expect(restored.url?.lastPathComponent == "index.html")
    }

    @Test func aStateWebKitRefusesLoadsTheURLAndSaysSo() async throws {
        let fixture = try await PageFixture("<p>First</p>", files: ["second.html": "<p>Second</p>"])
        defer { fixture.end() }
        let page = PageSurface()
        defer { page.end() }
        page.view.frame = fixture.page.view.frame
        let second = fixture.folder.appending(path: "second.html")
        var refused = false

        page.restore(Data("not a session".utf8), else: second) { refused = true }

        #expect(await page.settled(within: 10).error == nil)
        #expect(refused)
        #expect(page.url?.lastPathComponent == "second.html")
    }
}
