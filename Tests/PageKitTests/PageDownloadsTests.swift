import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageDownloadsTests {
    private let folder = URL(fileURLWithPath: "/Users/someone/Downloads")

    private func name(_ suggested: String, existing: Set<String> = [], downloads: PageDownloads = PageDownloads())
        -> String
    {
        downloads.destination(for: suggested, in: folder) { existing.contains($0.lastPathComponent) }
            .lastPathComponent
    }

    @Test func aFreeNameIsKept() {
        #expect(name("ZenTerm.dmg") == "ZenTerm.dmg")
    }

    @Test func aTakenNameGetsTheLowestFreeNumberBeforeItsExtension() {
        #expect(name("ZenTerm.dmg", existing: ["ZenTerm.dmg"]) == "ZenTerm 2.dmg")
        #expect(name("ZenTerm.dmg", existing: ["ZenTerm.dmg", "ZenTerm 2.dmg"]) == "ZenTerm 3.dmg")
        #expect(name("notes", existing: ["notes"]) == "notes 2")
    }

    @Test func aDownloadInProgressHoldsItsName() {
        var downloads = PageDownloads()
        _ = downloads.start(folder.appending(path: "ZenTerm.dmg"))
        #expect(name("ZenTerm.dmg", downloads: downloads) == "ZenTerm 2.dmg")
    }

    @Test func anEndedDownloadFreesItsNameForTheFolderToDecide() {
        var downloads = PageDownloads()
        let id = downloads.start(folder.appending(path: "ZenTerm.dmg"))
        downloads.end(id, failure: "The network connection was lost.")
        #expect(name("ZenTerm.dmg", downloads: downloads) == "ZenTerm.dmg")
    }

    @Test func aSuggestedNameStaysInTheFolderAndShows() {
        let saved = PageDownloads().destination(for: "../../.zshrc", in: folder) { _ in false }
        #expect(saved == folder.appending(path: "zshrc"))
        #expect(name("") == "Download")
        #expect(name("...") == "Download")
    }

    @Test func aDownloadStartsInProgressAndEndsOnce() {
        var downloads = PageDownloads()
        let saved = downloads.start(folder.appending(path: "a.zip"))
        let failed = downloads.start(folder.appending(path: "b.zip"))
        #expect(downloads.items.map(\.state) == [.inProgress, .inProgress])

        #expect(downloads.end(saved)?.state == .done)
        #expect(downloads.end(failed, failure: "Cancelled")?.state == .failed("Cancelled"))
        #expect(downloads.end(saved, failure: "late") == nil)
        #expect(downloads.items.map(\.state) == [.done, .failed("Cancelled")])
    }
}
