import AppKit
import PageKit
import Testing
import ZenTermTestSupport
import os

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

    private func open(
        _ name: String = "notes.md", theme: [String: String] = PageTheme.variables(),
        renderer: PageMarkdown? = MarkdownPage.renderer
    ) async throws -> PageSurface {
        let renderer = try #require(renderer, "the app ships no renderer")
        let page = PageSurface(markdown: renderer)
        pages.append(page)
        page.theme = theme
        page.load(folder.appending(path: name))
        let load = await page.settled(within: 10)
        #expect(load.error == nil, "\(load)")
        return page
    }

    private static let diagrams = """
        ```mermaid
        flowchart LR
          Start --> Finish
        ```

        ```mermaid
        flowchart LR
          A --> --> B
        ```
        """

    private static let drawn = """
        new Promise((done) => document.addEventListener('zenDiagramsDrawn', done, { once: true }))
        """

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

    @Test func aMermaidBlockDrawsInTheThemeAndAFailedOneReachesTheConsole() async throws {
        let shipped = try #require(MarkdownPage.renderer)
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let counting = PageMarkdown(
            parser: shipped.parser, highlighter: shipped.highlighter, renderer: shipped.renderer,
            stylesheet: shipped.stylesheet,
            mermaid: {
                loads.withLock { $0 += 1 }
                return await shipped.mermaid()
            })
        let file = folder.appending(path: "diagrams.md")
        try Self.diagrams.write(to: file, atomically: true, encoding: .utf8)
        var theme = PageTheme.variables()
        theme["--zen-ink-normal"] = "rgb(16 32 48 / 1)"
        let page = try await open(theme: theme, renderer: counting)
        #expect(loads.withLock { $0 } == 0, "a document with no diagram loaded Mermaid")

        page.load(file)
        _ = await page.settled(within: 5)
        _ = try await page.evaluate(
            """
            if (document.querySelector('[aria-busy]')) await \(Self.drawn);
            window.redrawn = \(Self.drawn);
            """, within: 5)

        let label = "getComputedStyle(document.querySelector('figure svg .nodeLabel')).color"
        #expect(try await value(label, in: page) == "\"rgb(16, 32, 48)\"")
        #expect(try await value("document.querySelectorAll('figure svg').length", in: page) == "1")
        #expect(
            try await value("document.querySelector('figure pre').textContent", in: page)
                == "\"flowchart LR\\n  A --> --> B\\n\"")
        let message = try await value("document.querySelector('figure .error').textContent", in: page)
        #expect(message.contains("Parse error"))
        let failures = page.console.entries
        #expect(failures.map(\.kind) == [.error])
        #expect(failures.first?.text.contains("Parse error") == true)
        #expect(failures.first?.source?.hasSuffix("diagrams.md:6") == true)

        theme["--zen-ink-normal"] = "rgb(64 80 96 / 1)"
        page.theme = theme
        _ = try await page.evaluate("await window.redrawn", within: 5)

        #expect(try await value(label, in: page) == "\"rgb(64, 80, 96)\"")
        #expect(page.console.entries == failures, "a redraw reported the failure again")
        #expect(loads.withLock { $0 } == 1)
    }
}
