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

    @Test func aServedPageFetchesModulesReloadsAtItsScrollAndReleasesItsFolder() async throws {
        folders.watchFolder = nil
        let page = PageSurface(folders: folders)
        defer { page.end() }
        page.load(site.appending(path: "index.html"))

        let load = await page.settled(within: 10)
        #expect(load.error == nil)
        let served = try #require(page.url)
        #expect(served.scheme == "http" && served.host() == "127.0.0.1")
        #expect(page.source == site.appending(path: "index.html"))
        #expect(await page.waitForText("fetched", within: 5))
        #expect(await page.waitForText("imported", within: 5))

        let script = try await loadTallPage(page)
        let servedFolder = try #require(page.servedFolders.keys.first)

        _ = try await page.evaluate("history.scrollRestoration = 'manual'; scrollTo(0, 1200)", within: 5)
        try "document.body.append('two');".write(to: script, atomically: true, encoding: .utf8)
        page.servedFolderChanged(servedFolder)
        await expectReloadAtScrollPosition(page)

        page.end()
        await waitUntil("the folder to stop", timeout: TestServerRoot.answerTimeout) {
            (try? await URLSession.shared.data(from: served)) == nil
        }
        #expect(folders.servedFolders.isEmpty)
    }

    @Test func aMissingFileShowsFileNotFound_andThePageLoadsWhenTheFileAppears() async throws {
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let report = site.appending(path: "report.html")
        page.load(report)

        _ = await page.settled(within: 10)
        #expect(page.failure?.missing == .file)
        #expect(page.failure?.url == report)
        await waitUntil("the folder to be watched", timeout: TestServerRoot.answerTimeout) {
            !folders.watchedFolders.isEmpty
        }

        try "<p>arrived</p>".write(to: report, atomically: true, encoding: .utf8)
        await waitUntil("the file to load", timeout: TestServerRoot.answerTimeout) { page.failure == nil }
        #expect(await page.waitForText("arrived", within: 5))
    }

    @Test func aMissingFolderShowsFolderNotFound_andThePageLoadsWhenTheFolderAppears() async throws {
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let later = root.scratch.appending(path: "later")
        page.load(later.appending(path: "report.html"))

        _ = await page.settled(within: 10)
        #expect(page.failure?.missing == .folder)

        try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)
        try "<p>arrived</p>".write(to: later.appending(path: "report.html"), atomically: true, encoding: .utf8)
        await waitUntil("the folder's page to load", timeout: TestServerRoot.answerTimeout) { page.failure == nil }
        #expect(await page.waitForText("arrived", within: 5))
    }

    @Test func aPageLoadedAtAFoldersServedAddressComesBackServedAfterTheAddressIsGone() async throws {
        folders.watchFolder = nil
        let file = site.appending(path: "index.html")
        let opened = PageSurface(folders: folders)
        defer { opened.end() }
        opened.load(file)
        try #require(await opened.settled(within: 10).error == nil)
        let served = try #require(opened.url)

        let visitor = PageSurface(folders: folders)
        defer { visitor.end() }
        visitor.load(served)
        try #require(await visitor.settled(within: 10).error == nil)
        #expect(visitor.savedAddress == file)
        let state = visitor.sessionState
        let address = try #require(visitor.savedAddress)
        let savedFolders = visitor.servedFolders

        opened.end()
        visitor.end()
        await waitUntil("the old served address to go", timeout: TestServerRoot.answerTimeout) {
            (try? await URLSession.shared.data(from: served)) == nil
        }

        let restored = PageSurface(folders: folders)
        defer { restored.end() }
        restored.restore(state, else: address, serving: savedFolders)
        #expect(await restored.settled(within: 10).error == nil)
        #expect(restored.source == file)
        #expect(await restored.waitForText("fetched", within: 5))
    }

    @Test func backAndForwardReachTheSameFilesAfterTheServerRestarts() async throws {
        folders.watchFolder = nil
        let elsewhere = try await LoopbackSite(["/": .init(status: 200, html: "<title>Elsewhere</title>")])
        defer { elsewhere.stop() }
        let names = ["first.html", "second.html", "third.html"]
        for name in names {
            try "<title>\(name)</title><body style=\"height: 5000px\">".write(
                to: site.appending(path: name), atomically: true, encoding: .utf8)
        }
        let files = names.map { site.appending(path: $0) }
        let page = PageSurface(folders: folders)
        let away = PageSurface(folders: folders)
        defer {
            page.end()
            away.end()
        }
        page.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        for file in files {
            page.load(file)
            try #require(await page.settled(within: 10).error == nil)
        }
        page.goBack()
        try #require(await page.settled(within: 5).title == names[1])
        for address in [files[0], elsewhere.url("/"), files[0]] {
            away.load(address)
            try #require(await away.settled(within: 10).error == nil)
        }
        away.goBack()
        try #require(await away.settled(within: 5).title == "Elsewhere")
        _ = try await away.evaluate("window.untouched = true; sessionStorage.setItem('kept', 'yes')", within: 5)
        let entries = page.history.map(\.id)
        let former = try #require(page.servedFolders.first)

        try #require(await root.hc(["server", "stop"]) == 0)
        let base = try await root.terminalServer().serveFolder(site)
        try #require(base != former.value)
        page.servedFolderMoved(former.key, to: base)
        away.servedFolderMoved(former.key, to: base)
        #expect(await page.settled(within: 10).title == names[1])
        #expect(page.history.map(\.id) == entries)
        #expect(page.history.map(\.file) == files.reversed())
        page.goBack()
        await expect(page, shows: files[0], at: base)
        page.goForward()
        await expect(page, shows: files[1], at: base)
        page.goForward()
        await expect(page, shows: files[2], at: base)
        page.goToHistoryEntry(try #require(entries.last))
        await expect(page, shows: files[0], at: base)

        #expect(try await away.evaluate("return window.untouched", within: 5) == "true")
        #expect(away.history.map(\.file) == [files[0], nil, files[0]])
        away.goForward()
        await expect(away, shows: files[0], at: base)
        #expect(away.history.map(\.offset) == [0, -1, -2])
        away.goBack()
        #expect(await away.settled(within: 5).title == "Elsewhere")
        #expect(try await away.evaluate("return sessionStorage.getItem('kept')", within: 5) == #""yes""#)
        away.goBack()
        await expect(away, shows: files[0], at: base)
        #expect(away.history.map(\.offset) == [2, 1, 0])
    }

    private func expect(_ page: PageSurface, shows file: URL, at base: URL) async {
        let load = await page.settled(within: 10)
        #expect(load.error == nil)
        #expect(load.status == 200)
        #expect(load.title == file.lastPathComponent)
        #expect(page.source == file)
        #expect(page.url == base.appending(path: file.lastPathComponent))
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

    @Test func writingAFileInTheFolderReloadsThePage_atItsScrollPosition() async throws {
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let script = try await loadTallPage(page)
        await waitUntil("the folder to be watched", timeout: TestServerRoot.answerTimeout) {
            !folders.watchedFolders.isEmpty
        }

        let offset = try await page.evaluate("scrollTo(0, 1200); return scrollY", within: 5)
        try #require(offset == "1200")
        let resource = try await LoopbackSite([:])
        defer { resource.stop() }
        try """
        history.scrollRestoration = 'manual';
        const pending = document.createElement('iframe');
        pending.id = 'pending';
        pending.src = '\(resource.url("/held"))';
        document.body.append('two', pending);
        addEventListener('pageshow', () => {
            scrollTo(0, 0);
            document.body.dataset.pageshowOffset = scrollY;
        }, { once: true });
        """.write(to: script, atomically: true, encoding: .utf8)
        await waitUntil("the new document to restore its scroll while loading") {
            try await page.evaluate("return [!!document.getElementById('pending'), scrollY]", within: 2)
                == "[true,1200]"
        }
        #expect(page.isLoading)
        _ = try await page.evaluate("document.getElementById('pending').remove()", within: 2)
        await expectReloadAtScrollPosition(page)
        #expect(try await page.evaluate("return document.body.dataset.pageshowOffset", within: 2) == #""0""#)
    }

    @Test func aPageThatCancelsTheChangeEventReadsTheChangeItself_withNoReload() async throws {
        let page = PageSurface(folders: folders)
        defer { page.end() }
        let data = site.appending(path: "live.json")
        try #"{"said": "first"}"#.write(to: data, atomically: true, encoding: .utf8)
        let live = site.appending(path: "live.html")
        try """
        <p id="said">waiting</p>
        <script>
        const read = () => fetch('live.json', { cache: 'no-store' }).then(r => r.json())
            .then(d => { document.getElementById('said').textContent = d.said; });
        addEventListener('zenchange', (event) => { event.preventDefault(); read(); });
        read();
        </script>
        """.write(to: live, atomically: true, encoding: .utf8)
        page.load(live)
        #expect(await page.settled(within: 10).error == nil)
        #expect(await page.waitForText("first", within: 5))
        await waitUntil("the folder to be watched", timeout: TestServerRoot.answerTimeout) {
            !folders.watchedFolders.isEmpty
        }
        _ = try await page.evaluate("window.sameDocument = true", within: 5)

        try #"{"said": "second"}"#.write(to: data, atomically: true, encoding: .utf8)

        #expect(await page.waitForText("second", within: 5))
        #expect(try await page.evaluate("return window.sameDocument === true", within: 5) == "true")
    }

    private func expectReloadAtScrollPosition(_ page: PageSurface) async {
        #expect(await page.waitForText("two", within: 5))
        #expect(await page.settled(within: 5).error == nil)
        await waitUntil("the reload to keep its scroll") {
            try await page.evaluate("return scrollY", within: 5) == "1200"
        }
    }
}
