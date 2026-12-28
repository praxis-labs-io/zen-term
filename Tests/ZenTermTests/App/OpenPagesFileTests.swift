import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OpenPagesFileTests {
    @Test(arguments: [
        "md", "markdown", "html", "htm", "json", "txt", "pdf", "png", "jpg", "jpeg", "gif", "webp", "svg", "avif",
        "mp4", "webm", "mp3", "wav", "MD",
    ])
    func aFileAPageShowsIsOffered(_ ext: String) {
        #expect(PageFileKind.isShown("/work/file.\(ext)"))
    }

    @Test(arguments: ["/work/clip.mov", "/work/main.swift", "/work/Makefile", "/work/md", "/work/notes.md:12"])
    func aFileAPageWouldDownloadIsNot(_ path: String) {
        #expect(!PageFileKind.isShown(path))
    }
}
