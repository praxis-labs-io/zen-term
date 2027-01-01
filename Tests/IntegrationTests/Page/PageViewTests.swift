import AppKit
import Testing
import ZenTermTestSupport

@testable import PageKit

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
        let (window, other) = (Self.unshownWindow(), Self.unshownWindow())
        defer {
            window.close()
            other.close()
        }

        #expect(!page.hasWebView)
        window.contentView?.addSubview(page.view)

        #expect(page.hasWebView, "a page shown in a window made no web view")

        page.view.setFrameSize(NSSize(width: 120, height: 80))
        page.view.removeFromSuperview()
        page.frame.beginAnimating(in: window)
        page.frame.beginAnimating(in: window)
        #expect(page.window === window && page.view.window == nil)
        #expect(page.webView.visibleRect.isEmpty, "a hidden page could draw or take the pointer")
        #expect(page.webView.frame.size == NSSize(width: 120, height: 80))
        page.view.setFrameSize(NSSize(width: 200, height: 100))
        #expect(page.webView.frame.size == NSSize(width: 200, height: 100), "a page missed its pane's resize")

        other.contentView?.addSubview(page.view)
        #expect(page.webView.isDescendant(of: page.view), "a page shown during a call was not where it was shown")
        #expect(page.window === other)
        page.view.removeFromSuperview()
        #expect(page.window === window, "a page hidden again during a call stopped animating")

        page.frame.endAnimating()
        #expect(page.window === window, "one call's end stopped another's animations")
        page.frame.endAnimating()
        #expect(page.webView.isDescendant(of: page.view) && page.window == nil)
        #expect(window.contentView?.subviews.isEmpty == true)
    }

    private static func unshownWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func aPageInNoWindowDrawsWhatItShows() async throws {
        let file = try Self.file("<body style='margin:0;background:rgb(255,0,0)'></body>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }
        page.view.setFrameSize(NSSize(width: 120, height: 80))
        page.load(file)
        _ = await page.settled(within: 10)

        let drawn = try #require(await page.drawnImage(), "a page in no window drew nothing")

        #expect(page.view.window == nil)
        #expect(CGFloat(drawn.image.width) / drawn.scale == 120)
        let color = NSBitmapImageRep(cgImage: drawn.image).colorAt(x: drawn.image.width / 2, y: drawn.image.height / 2)
            .flatMap { $0.usingColorSpace(.sRGB) }
        #expect(
            (color?.redComponent ?? 0) > 0.9 && (color?.greenComponent ?? 1) < 0.3 && (color?.blueComponent ?? 1) < 0.3,
            "\(String(describing: color))")

        let window = Self.unshownWindow()
        defer { window.close() }
        var ran = false
        await #expect(throws: PageAnimationError.noFrame(0.1)) {
            try await page.animating(in: window, firstFrameLimit: 0.1) { ran = true }
        }
        #expect(!ran, "a script ran in a page that did not animate")
        #expect(page.window == nil)
    }

    @Test func aSizedPageInNoWindowLaysOutAgainAndDrawsItsWholeViewport() async throws {
        let file = try Self.file(
            "<!doctype html><style>body{color:rgb(255,0,0)}@media(min-width:700px){body{color:rgb(0,0,255)}}</style>")
        defer { try? FileManager.default.removeItem(at: file) }
        let page = PageSurface()
        defer { page.end() }
        page.view.setFrameSize(NSSize(width: 120, height: 80))
        page.viewport = NSSize(width: 390, height: 844)
        page.load(file)
        _ = await page.settled(within: 5)
        let first = try await page.evaluate(
            """
            window.kept = 7;
            window.resizes = 0;
            window.resized = new Promise((done) => addEventListener('resize', () => { resizes++; done() }));
            return [innerWidth, innerHeight]
            """, within: 2)
        #expect(first == "[390,844]")

        page.viewport = NSSize(width: 768, height: 1024)
        #expect(await page.laidOutAtViewport(within: 5))
        let shown = try await page.evaluate(
            "return [innerWidth, innerHeight, getComputedStyle(document.body).color, window.kept]", within: 2)
        #expect(shown == #"[768,1024,"rgb(0, 0, 255)",7]"#)
        let drawn = try #require(await page.drawnImage())
        #expect(CGFloat(drawn.image.width) / drawn.scale == 768)

        #expect(try await page.evaluate("await resized; return resizes", within: 5) == "1")
        page.view.setFrameSize(NSSize(width: 384, height: 1100))
        #expect(page.view.convert(page.webView.bounds, from: page.webView).size == NSSize(width: 384, height: 512))
        page.view.setFrameSize(NSSize(width: 900, height: 1100))
        #expect(page.view.convert(page.webView.bounds, from: page.webView).size == NSSize(width: 768, height: 1024))
        page.view.setFrameSize(.zero)
        page.view.setFrameSize(NSSize(width: 120, height: 80))
        #expect(page.view.convert(page.webView.bounds, from: page.webView).size == NSSize(width: 60, height: 80))
        let kept = try await page.evaluate(
            "await new Promise((done) => setTimeout(done, 100)); return [innerWidth, innerHeight, resizes]", within: 2)
        #expect(kept == "[768,1024,1]", "the page saw its pane resize")

        page.viewport = nil
        #expect(await page.laidOutAtViewport(within: 5))
        #expect(try await page.evaluate("return [innerWidth, innerHeight]", within: 2) == "[120,80]")
        page.view.setFrameSize(.zero)
        page.view.setFrameSize(NSSize(width: 200, height: 100))
        #expect(page.view.convert(page.webView.bounds, from: page.webView).size == NSSize(width: 200, height: 100))

        #expect(await page.laidOutAtViewport(within: 5))
        let settles = "await new Promise((done) => setTimeout(done, 100));"
        _ = try await page.evaluate(
            "\(settles) window.widths = []; addEventListener('resize', () => widths.push(innerWidth)); return null",
            within: 2)
        page.viewport = NSSize(width: 768, height: 1024)
        #expect(await page.laidOutAtViewport(within: 5))
        #expect(
            try await page.evaluate("\(settles) return widths", within: 2) == "[768]", "the page saw its drawn size")
    }
}
