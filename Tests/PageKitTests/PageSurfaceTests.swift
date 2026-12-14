import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
final class PageSurfaceTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "PageSurfaceTests-\(UUID().uuidString)")
    private let page = PageSurface()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    isolated deinit {
        page.end()
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ html: String) throws -> URL {
        let file = folder.appending(path: name)
        try html.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    @Test func aLoadSettlesWithItsURLAndTitle_andReadsItsVisibleText() async throws {
        let first = try file("first.html", "<title>First</title><p>Hello</p><p hidden>Secret</p>")

        try page.load(first.path)
        let load = await page.settled(within: 5)

        #expect(load.error == nil)
        #expect(load.url == first.absoluteString)
        #expect(load.title == "First")
        #expect(try await page.text(within: 5) == "Hello")
    }

    @Test func backForwardAndReloadMoveThroughItsHistory() async throws {
        let first = try file("first.html", "<title>First</title><p>First</p>")
        let second = try file("second.html", "<title>Second</title><p>Second</p>")
        page.load(first)
        _ = await page.settled(within: 5)
        page.load(second)
        _ = await page.settled(within: 5)
        #expect(page.canGoBack && !page.canGoForward)

        page.goBack()
        #expect(await page.settled(within: 5).url == first.absoluteString)
        #expect(try await page.text(within: 5) == "First")
        #expect(page.canGoForward)

        page.goForward()
        #expect(await page.settled(within: 5).url == second.absoluteString)

        try "<title>Second</title><p>Changed</p>".write(to: second, atomically: true, encoding: .utf8)
        page.reload()
        #expect(await page.settled(within: 5).error == nil)
        #expect(try await page.text(within: 5) == "Changed")
    }

    @Test func aMissingFileFailsWithTheReason() async throws {
        page.load(folder.appending(path: "missing.html"))

        let load = await page.settled(within: 5)

        #expect(load.error != nil)
    }

    @Test func reloadLoadsAPageWhoseFirstLoadFailed() async throws {
        let late = folder.appending(path: "late.html")
        page.load(late)
        #expect(await page.settled(within: 5).error != nil)
        try "<title>Late</title><p>Here now</p>".write(to: late, atomically: true, encoding: .utf8)

        page.reload()

        #expect(await page.settled(within: 5).error == nil)
        #expect(try await page.text(within: 5) == "Here now")
    }

    @Test func backAndForwardWithinOnePageSettleAtOnce() async throws {
        let app = try file("app.html", "<title>App</title><p>App</p><p id=settings>Settings</p>")
        page.load(app)
        _ = await page.settled(within: 5)
        page.load(try #require(URL(string: app.absoluteString + "#settings")))
        #expect(await page.settled(within: 1).error == nil)
        #expect(page.canGoBack)

        page.goBack()
        let back = await page.settled(within: 1)
        page.goForward()
        let forward = await page.settled(within: 1)

        #expect(back.error == nil)
        #expect(back.url == app.absoluteString)
        #expect(forward.error == nil)
        #expect(forward.url == app.absoluteString + "#settings")
    }

    @Test func aReadThePageNeverAnswersTimesOut() async throws {
        let held = try file(
            "held.html",
            "<p>Hi</p><script>Object.defineProperty(document.body, 'innerText', { get() { for (;;) {} } })</script>")
        page.load(held)
        #expect(await page.settled(within: 5).error == nil)

        await #expect(throws: PageScriptError.timedOut(0.2)) { try await self.page.text(within: 0.2) }
    }

    @Test func itsUserAgentNamesSafari() async throws {
        let agent = try file("agent.html", "<body><script>document.body.innerText = navigator.userAgent</script>")
        page.load(agent)
        _ = await page.settled(within: 5)

        #expect(try await page.text(within: 5).hasSuffix("Safari/605.1.15"))
    }

    @Test func textThatNamesNothingLoadsNothing() {
        #expect(throws: PageAddress.Refusal.controlCharacter) { try page.load("localhost:3000/\na") }
        #expect(page.url == nil)
    }
}
