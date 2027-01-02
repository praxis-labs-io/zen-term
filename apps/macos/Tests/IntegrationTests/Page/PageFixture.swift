import AppKit
import PageKit

// A page loaded from HTML written to a file of its own, with no window, for reading it the way a pane would.
@MainActor
final class PageFixture {
    let page: PageSurface
    let folder: URL

    convenience init(
        _ html: String, files: [String: String] = [:], downloadsFolder: URL? = nil, size: NSSize = .zero
    ) async throws {
        try self.init(deferred: html, files: files, downloadsFolder: downloadsFolder, size: size)
        let load = await page.settled(within: 10)
        if let error = load.error { throw FixtureError(reason: error) }
    }

    init(
        deferred html: String, files: [String: String] = [:], downloadsFolder: URL? = nil, size: NSSize = .zero
    ) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "PageKitTests-\(UUID().uuidString)")
        page = PageSurface(downloadsFolder: downloadsFolder ?? folder.appending(path: "Downloads"))
        page.view.setFrameSize(size)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, contents) in files {
            try contents.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let file = folder.appending(path: "index.html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        page.load(file)
    }

    func end() {
        page.end()
        try? FileManager.default.removeItem(at: folder)
    }

    struct FixtureError: Error {
        let reason: String
    }
}
