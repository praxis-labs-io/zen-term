import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageDownloadTests {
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

        _ = try await page.evaluate("document.querySelector('a').click()", within: 5)
        await waitUntil("the download to end") { page.downloads.items.first.map { $0.state != .inProgress } == true }

        let saved = try #require(page.downloads.items.first)
        #expect(saved.state == .done)
        #expect(saved.file.lastPathComponent == "disk 2.dmg")
        #expect(try String(contentsOf: saved.file, encoding: .utf8) == "image")
        let load = await page.settled(within: 5)
        #expect(load.error == nil)
        #expect(page.url == shown)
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

        _ = try await page.evaluate("document.querySelector('a').click()", within: 5)
        await waitUntil("the download to end") { page.downloads.items.first.map { $0.state != .inProgress } == true }

        let saved = try #require(page.downloads.items.first)
        #expect(saved.state == .done)
        #expect(saved.file.lastPathComponent == "notes.txt")
        #expect(try String(contentsOf: saved.file, encoding: .utf8) == "hi")
        #expect(page.url?.lastPathComponent == "index.html")
    }
}
