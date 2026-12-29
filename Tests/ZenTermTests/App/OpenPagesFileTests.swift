import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OpenPagesFileTests {
    @Test(arguments: [
        "md", "markdown", "html", "htm", "json", "txt", "pdf", "png", "jpg", "jpeg", "gif", "webp", "svg", "avif",
        "heic", "mp4", "mov", "webm", "mp3", "wav", "m4a", "MD", "swift", "log", "yaml", "RS",
        "csv", "tsv",
    ])
    func aFileAPageShowsIsOffered(_ ext: String) {
        #expect(PageFileKind.isShown("/work/file.\(ext)"))
    }

    @Test(arguments: ["/work/app.zip", "/work/ZenTerm.dmg", "/work/a.o", "/work/notes.md:12"])
    func aFileAPageWouldDownloadIsNot(_ path: String) {
        #expect(!PageFileKind.isShown(path))
    }

    @Test(arguments: ["/work/Makefile", "/work/.gitignore", "/work/v1.2/LICENSE"])
    func aNameWithNoExtensionIsOfferedAsText(_ path: String) {
        #expect(PageFileKind.isShown(path))
    }

    @Test func aLinkedLineIsThePlaceInThePage_butNeverSkipsTheQuestion() {
        let file = URL(fileURLWithPath: "/work/a #1.swift")
        #expect(
            OpenPages.LinkedPage.opens(file).atLine(42)
                == .opens(URL(string: "file:///work/a%20%231.swift#L42")!))
        #expect(OpenPages.LinkedPage.opens(file).atLine(nil) == .opens(file))
        #expect(OpenPages.LinkedPage.asksFirst(file).atLine(42) == .asksFirst(file))
    }
}
