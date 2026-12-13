import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageDownloadTests {
    private final class PromptRecorder: PageSurfaceDelegate {
        var names: [String] = []
        var sites: [String] = []
        var answer: ((Bool) -> Void)?

        func pageDidChange(_ page: PageSurface) {}
        func pageWantsFocus(_ page: PageSurface) {}
        func pageDidFinishLoad(_ page: PageSurface) {}
        func page(_ page: PageSurface, ended download: PageDownloads.Item) {}

        func page(
            _ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void
        ) {
            names.append(name)
            sites.append(site)
            self.answer = answer
        }
    }

    @Test func aSubframeDownloadIsBlocked() {
        #expect(PageDownloadPolicy(sourceIsMain: false, targetIsMain: true, requestedByApp: false) == .block)
        #expect(PageDownloadPolicy(sourceIsMain: true, targetIsMain: false, requestedByApp: false) == .block)
        #expect(PageDownloadPolicy(sourceIsMain: false, targetIsMain: false, requestedByApp: true) == .block)
    }

    @Test func anAppRequestedDownloadIsAutomatic() {
        #expect(PageDownloadPolicy(sourceIsMain: true, targetIsMain: true, requestedByApp: true) == .automatic)
    }

    @Test func aPageRequestedMainFrameDownloadNeedsConfirmation() {
        #expect(PageDownloadPolicy(sourceIsMain: true, targetIsMain: true, requestedByApp: false) == .confirm)
    }

    @Test func aFileThePageCannotShowSavesBesideATakenNameAndThePageStays() async throws {
        let downloads = FileManager.default.temporaryDirectory.appending(path: "PageDownloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        try "older".write(to: downloads.appending(path: "disk.dmg"), atomically: true, encoding: .utf8)
        let fixture = try await PageFixture(
            #"<a href="disk.dmg">Get it</a>"#, files: ["disk.dmg": "image"], downloadsFolder: downloads)
        defer { fixture.end() }
        let page = fixture.page
        let shown = page.url
        let prompt = PromptRecorder()
        page.delegate = prompt

        page.load(fixture.folder.appending(path: "disk.dmg"))
        await waitUntil("the download to end") { page.downloads.items.first.map { $0.state != .inProgress } == true }

        let saved = try #require(page.downloads.items.first)
        #expect(saved.state == .done)
        #expect(saved.file.lastPathComponent == "disk 2.dmg")
        #expect(try String(contentsOf: saved.file, encoding: .utf8) == "image")
        let load = await page.settled(within: 5)
        #expect(load.error == nil)
        #expect(prompt.names.isEmpty)
        #expect(page.url == shown)
    }

    @Test func cancelLeavesThePageAndSavesNothing() async throws {
        let fixture = try await PageFixture(
            #"<p>Still here</p><a href="disk.dmg">Get it</a>"#, files: ["disk.dmg": "image"])
        defer { fixture.end() }
        let page = fixture.page
        let shown = page.url
        let prompt = PromptRecorder()
        page.delegate = prompt

        _ = try await page.evaluate("document.querySelector('a').click()", within: 5)
        await waitUntil("the download to ask for confirmation") { prompt.answer != nil }
        let answer = try #require(prompt.answer)
        answer(false)

        #expect(await page.settled(within: 5).error == nil)
        #expect(try await page.text(within: 5).contains("Still here"))
        #expect(page.url == shown)
        #expect(page.downloads.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: page.downloadsFolder.appending(path: "disk.dmg").path))
    }

    // A file page is an opaque origin, which WebKit refuses the `download` attribute, so the link is the page's own blob.
    @Test func aDownloadLinkSavesAFileThePageCouldShow() async throws {
        let fixture = try await PageFixture(
            """
            <a download="notes.txt">Notes</a>
            <script>
            document.querySelector('a').href = URL.createObjectURL(new Blob(['hi'], { type: 'text/plain' }));
            </script>
            """)
        defer { fixture.end() }
        let page = fixture.page
        let prompt = PromptRecorder()
        page.delegate = prompt

        _ = try await page.evaluate("document.querySelector('a').click()", within: 5)
        await waitUntil("the download to ask for confirmation") { prompt.answer != nil }
        #expect(prompt.names == ["notes.txt"])
        #expect(prompt.sites == ["this Mac"])
        #expect(page.downloads.items.isEmpty)
        let answer = try #require(prompt.answer)
        answer(true)
        await waitUntil("the download to end") { page.downloads.items.first.map { $0.state != .inProgress } == true }

        let saved = try #require(page.downloads.items.first)
        #expect(saved.state == .done)
        #expect(saved.file.lastPathComponent == "notes.txt")
        #expect(try String(contentsOf: saved.file, encoding: .utf8) == "hi")
        #expect(page.url?.lastPathComponent == "index.html")
    }
}
