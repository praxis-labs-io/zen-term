import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class MarkdownPageTests {
    private let folder = FileManager.default.temporaryDirectory.appending(
        path: "MarkdownPageTests-\(UUID().uuidString)")
    private var pages: [PageSurface] = []

    static let notes = """
        # Release notes

        Some *emphasis* and `inline code`.

        | Name | Count |
        | ---- | ----- |
        | pears | 3 |

        - [ ] write the docs
        - [x] ship the build

        ```swift
        let answer = 42
        ```

        ![a dot](dot.png)

        <iframe src="about:blank"></iframe>
        """

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.notes.write(to: folder.appending(path: "notes.md"), atomically: true, encoding: .utf8)
        let dot = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try #require(dot?.representation(using: .png, properties: [:])).write(to: folder.appending(path: "dot.png"))
    }

    isolated deinit {
        for page in pages { page.end() }
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ name: String = "notes.md", theme: [String: String] = PageTheme.variables()) async throws
        -> PageSurface
    {
        let renderer: PageMarkdown = try #require(MarkdownPage.renderer, "the app ships no renderer")
        let page = PageSurface(markdown: renderer)
        pages.append(page)
        page.theme = theme
        page.load(folder.appending(path: name))
        let load = await page.settled(within: 10)
        #expect(load.error == nil, "\(load)")
        return page
    }

    private func value(_ script: String, in page: PageSurface) async throws -> String {
        try await page.evaluate("return \(script)", within: 5)
    }

    @Test func aMarkdownFileRendersItsHeadingsTablesTaskListsCodeAndRelativeImages() async throws {
        let page = try await open()

        #expect(try await value("document.querySelector('h1')?.textContent", in: page) == "\"Release notes\"")
        #expect(try await value("document.querySelector('td')?.textContent", in: page) == "\"pears\"")
        #expect(
            try await value("[...document.querySelectorAll('li.task input')].map((box) => box.checked)", in: page)
                == "[false,true]")
        #expect(
            try await value("document.querySelector('pre code.language-swift')?.textContent", in: page)
                == "\"let answer = 42\\n\"")
        #expect(try await value("document.querySelector('iframe') === null", in: page) == "true")
        #expect(try await page.text(within: 5).contains("<iframe"))
        let image = "document.querySelector('img')"
        #expect(
            try await page.evaluate(
                "const image = \(image); await image.decode(); return image.naturalWidth", within: 5) == "2",
            "the relative image did not load")
    }

    @Test func aNewThemeRecolorsAnOpenPageWithoutAReload() async throws {
        var theme = PageTheme.variables()
        theme["--zen-background"] = "#102030"
        let page = try await open(theme: theme)
        _ = try await page.evaluate("window.loadedOnce = true", within: 5)
        let background = "getComputedStyle(document.documentElement).backgroundColor"
        #expect(try await value(background, in: page) == "\"rgb(16, 32, 48)\"")

        theme["--zen-background"] = "#405060"
        page.theme = theme

        await waitUntil("the page to take the new background") {
            try await self.value(background, in: page) == "\"rgb(64, 80, 96)\""
        }
        #expect(try await value("window.loadedOnce === true", in: page) == "true", "the new theme reloaded the page")
    }
}
