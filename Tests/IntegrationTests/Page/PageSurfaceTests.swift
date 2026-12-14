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
}
