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

    @Test func onlyAProgramsLinkToAFileThatRunsScriptsAsksFirst() {
        for name in ["a.html", "a.HTM", "a.svg"] {
            let file = URL(fileURLWithPath: "/work/\(name)")
            #expect(OpenPages.asksFirst(file, isProgramLink: true))
            #expect(!OpenPages.asksFirst(file, isProgramLink: false))
        }
        #expect(!OpenPages.asksFirst(URL(fileURLWithPath: "/work/a.md"), isProgramLink: true))
    }

    @Test func aPathOnAnotherMachineReadsFromThatMachinesHome() {
        let home = URL(fileURLWithPath: "/home/drew", isDirectory: true)
        #expect(OpenPages.file(at: "/work/a b.md", home: nil)?.path == "/work/a b.md")
        #expect(OpenPages.file(at: "~/notes.md", home: home)?.path == "/home/drew/notes.md")
        #expect(OpenPages.file(at: "docs/notes.md", home: home)?.path == "/home/drew/docs/notes.md")
        #expect(OpenPages.file(at: "~/notes.md", home: nil) == nil)
    }
}
