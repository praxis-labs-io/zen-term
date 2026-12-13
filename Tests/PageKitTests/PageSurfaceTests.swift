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

    @Test func aReadThePageNeverAnswersTimesOut() async throws {
        let held = try file(
            "held.html",
            "<p>Hi</p><script>Object.defineProperty(document.body, 'innerText', { get() { for (;;) {} } })</script>")
        page.load(held)
        #expect(await page.settled(within: 5).error == nil)

        await #expect(throws: PageReadError.timedOut(0.2)) { try await self.page.text(within: 0.2) }
    }

    @Test func textThatNamesNothingLoadsNothing() {
        #expect(throws: PageAddress.Refusal.controlCharacter) { try page.load("localhost:3000/\na") }
        #expect(page.url == nil)
    }
}
