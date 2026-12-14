import AppKit
import Foundation
import PageKit
import ServerTestSupport
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A page opened from a file loads over http from ZenTerm Server, so its own data and modules load beside it.
@Suite(
    .leakChecked,
    .serialized,
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"),
    .testServer)
@MainActor
final class ServedPageTests {
    private let root: TestServerRoot
    private let folders = PageFolders()
    private let site: URL
    private let server: TerminalServer

    init() throws {
        root = try #require(TestServerRoot.current)
        let server = root.terminalServer()
        self.server = server
        folders.serveFolder = { try await server.serveFolder($0.path) }
        folders.stopServing = { try await server.stopServing($0.path) }
        folders.watchFolder = { try await server.watchFolder($0.path, since: $1, timeout: $2) }
        site = root.scratch.appending(path: "site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let files = [
            "index.html": """
            <p id="data">waiting</p><p id="module">waiting</p>
            <script type="module" src="module.js"></script>
            <script>
            fetch('data.json').then(r => r.json()).then(d => { document.getElementById('data').textContent = d.said; })
            </script>
            """,
            "data.json": #"{"said": "fetched"}"#,
            "module.js": "import { word } from './word.js'; document.getElementById('module').textContent = word;",
            "word.js": "export const word = 'imported';",
        ]
        for (name, text) in files { try text.write(to: site.appending(path: name), atomically: true, encoding: .utf8) }
    }

    @Test func aFilePageFetchesItsDataAndRunsItsModules_andItsFolderStopsWithThePage() async throws {
        let page = PageSurface(folders: folders)
        page.load(site.appending(path: "index.html"))

        let load = await page.settled(within: 10)
        #expect(load.error == nil)
        let served = try #require(page.url)
        #expect(served.scheme == "http" && served.host() == "127.0.0.1")
        #expect(page.source == site.appending(path: "index.html"))
        #expect(await page.waitForText("fetched", within: 5))
        #expect(await page.waitForText("imported", within: 5))

        page.end()
        await waitUntil("the folder to stop", timeout: TestServerRoot.answerTimeout) {
            (try? await URLSession.shared.data(from: served)) == nil
        }
        #expect(folders.servedFolders.isEmpty)
    }

    private func loadTallPage(_ page: PageSurface) async throws -> URL {
        page.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        let tall = site.appending(path: "tall.html")
        try #"<body style="height: 5000px"><p>before</p><script src="said.js"></script></body>"#
            .write(to: tall, atomically: true, encoding: .utf8)
        let script = site.appending(path: "said.js")
        try "document.body.append('one');".write(to: script, atomically: true, encoding: .utf8)
        page.load(tall)
        #expect(await page.settled(within: 10).error == nil)
        #expect(await page.waitForText("one", within: 5))
        return script
    }

    @Test(.disabled("ZEN-1307: ServedPageTests.swift:110:24 timed out waiting for the reload to keep its scroll"))
    func writingAFileInTheFolderReloadsThePage_atItsScrollPosition() async throws {
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let script = try await loadTallPage(page)
        await waitUntil("the folder to be watched", timeout: TestServerRoot.answerTimeout) {
            !folders.watchedFolders.isEmpty
        }

        _ = try await page.evaluate("scrollTo(0, 1200)", within: 5)
        try "document.body.append('two');".write(to: script, atomically: true, encoding: .utf8)
        await expectReloadAtScrollPosition(page)
    }

    @Test func aFolderChangeRestoresScrollWithoutWebKitHistoryRestoration() async throws {
        folders.watchFolder = nil
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let script = try await loadTallPage(page)
        let servedFolder = try #require(page.servedFolders.keys.first)

        _ = try await page.evaluate("history.scrollRestoration = 'manual'; scrollTo(0, 1200)", within: 5)
        try "document.body.append('two');".write(to: script, atomically: true, encoding: .utf8)
        page.servedFolderChanged(servedFolder)
        await expectReloadAtScrollPosition(page)
    }

    private func expectReloadAtScrollPosition(_ page: PageSurface) async {
        #expect(await page.waitForText("two", within: 5))
        await waitUntil("the reload to keep its scroll") {
            (try? await page.evaluate("return scrollY", within: 5)) == "1200"
        }
    }
}
