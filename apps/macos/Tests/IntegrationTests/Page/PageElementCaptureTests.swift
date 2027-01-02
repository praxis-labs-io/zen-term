import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageElementCaptureTests {
    private static let html = """
        <!doctype html><style>
        html, #scroller { scroll-behavior: smooth }
        body { margin: 0 }
        #scroller { height: 200px; overflow: auto }
        #red { width: 120px; height: 80px; margin-left: 20.25px; background: rgb(255, 0, 0) }
        </style>
        <div style="height: 1000px"></div>
        <div id="scroller"><div style="height: 700px"></div><div id="red"></div><div style="height: 500px"></div></div>
        <div style="height: 1000px"></div>
        """

    @Test func anElementOutOfViewInANestedScroller_isDrawnAlone_andEveryScrollerReturns() async throws {
        let fixture = try await PageFixture(Self.html, size: NSSize(width: 400, height: 300))
        defer { fixture.end() }
        let page = fixture.page
        let offsets = "return [scrollY, document.getElementById('scroller').scrollTop]"
        let scrolled = try await page.evaluate(
            """
            scrollTo({ top: 50, behavior: 'instant' });
            document.getElementById('scroller').scrollTo({ top: 10, behavior: 'instant' });
            \(offsets)
            """, within: 2)
        #expect(scrolled == "[50,10]")

        let drawn = try #require(try await page.drawnElement("#red"))

        #expect(CGFloat(drawn.image.width) / drawn.scale == 120)
        #expect(CGFloat(drawn.image.height) / drawn.scale == 80)
        let image = NSBitmapImageRep(cgImage: drawn.image)
        let right = drawn.image.width - 1
        let bottom = drawn.image.height - 1
        for (x, y) in [(0, 0), (right, 0), (0, bottom), (right, bottom), (right / 2, bottom / 2)] {
            let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            #expect(
                (color?.redComponent ?? 0) > 0.9 && (color?.greenComponent ?? 1) < 0.3,
                "\(x), \(y): \(String(describing: color))")
        }
        #expect(try await page.evaluate(offsets, within: 2) == "[50,10]")

        await #expect(throws: PageElementError.noMatch) { try await page.drawnElement("#missing") }
        let tooLarge = await #expect(throws: PageElementError.self) { try await page.drawnElement("body") }
        guard case .tooLarge(_, let viewport) = tooLarge else {
            Issue.record("A body taller than the viewport threw \(String(describing: tooLarge)).")
            return
        }
        #expect(viewport == CGSize(width: 400, height: 300))
        #expect(try await page.evaluate(offsets, within: 2) == "[50,10]")
    }
}
