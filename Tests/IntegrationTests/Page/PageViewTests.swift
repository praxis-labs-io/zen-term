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

    @Test func aPageInNoWindowDrawsWhatItShows() async throws {
        let t0 = ContinuousClock.now
        defer { print("PROBE view-end \(ContinuousClock.now - t0)") }
        let file = try Self.file("<body style='margin:0;background:rgb(255,0,0)'></body>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }
        print("PROBE view-made \(ContinuousClock.now - t0)")
        page.view.setFrameSize(NSSize(width: 120, height: 80))
        print("PROBE view-sized \(ContinuousClock.now - t0)")
        page.load(file)
        print("PROBE view-load \(ContinuousClock.now - t0)")
        _ = await page.settled(within: 10)
        print("PROBE view-settled \(ContinuousClock.now - t0)")

        let drawn = try #require(await page.drawnImage(), "a page in no window drew nothing")
        print("PROBE view-drawn \(ContinuousClock.now - t0)")

        #expect(page.view.window == nil)
        #expect(CGFloat(drawn.image.width) / drawn.scale == 120)
        let color = NSBitmapImageRep(cgImage: drawn.image).colorAt(x: drawn.image.width / 2, y: drawn.image.height / 2)
            .flatMap { $0.usingColorSpace(.sRGB) }
        #expect(
            (color?.redComponent ?? 0) > 0.9 && (color?.greenComponent ?? 1) < 0.3 && (color?.blueComponent ?? 1) < 0.3,
            "\(String(describing: color))")
    }
}
