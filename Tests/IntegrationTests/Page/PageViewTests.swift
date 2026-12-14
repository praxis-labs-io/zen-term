import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageViewTests {
    private static func file(_ html: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "PageViewTests-\(UUID().uuidString).html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private static func image() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func aLoadMakesNoWebViewUntilAReadNeedsThePage() async throws {
        let file = try Self.file("<p>Hi</p>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }

        page.load(file)

        #expect(!page.hasWebView, "a page in no window made its web view")
        #expect(page.url == file)
        let load = await page.settled(within: 10)
        #expect(page.hasWebView)
        #expect(load.error == nil && load.url == file.absoluteString, "\(load)")
    }

    @Test func aPageMakesItsWebViewWhenItsViewEntersAWindow() throws {
        let page = PageSurface()
        defer { page.end() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        #expect(!page.hasWebView)
        window.contentView?.addSubview(page.view)

        #expect(page.hasWebView, "a page shown in a window made no web view")
    }

    @Test func navigationWaitsForThePendingCover() async throws {
        let file = try Self.file("<p>Hi</p>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }
        let cover = try Self.image()
        let (released, release) = AsyncStream<Void>.makeStream()
        page.prepareCover {
            for await _ in released { return (cover, 2) }
            return nil
        }
        page.load(file)
        let load = Task { await page.settled(within: 5) }

        await waitUntil("the web view to exist") { page.hasWebView }
        #expect(!page.isLoading)
        release.yield(())
        release.finish()
        await page.waitForCover()
        #expect(page.isCovered)
        #expect(await load.value.error == nil)
    }

    @Test func aCoverShowsUntilThePageLoads_andNoneTakesAfter() async throws {
        let file = try Self.file("<p>Hi</p>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }

        page.cover(with: try Self.image(), scale: 2)
        #expect(page.isCovered)
        page.load(file)
        _ = await page.settled(within: 10)

        #expect(!page.isCovered, "the page loaded under its cover")
        page.cover(with: try Self.image(), scale: 2)
        #expect(!page.isCovered, "a cover set after the page drew hid it")
    }
}
