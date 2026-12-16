import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct HeaderAddressTests {
    private let home = URL(fileURLWithPath: "/Users/me")
    private let workspace = URL(fileURLWithPath: "/Users/me/Dev/app")

    private func site(_ text: String) throws -> HeaderAddress {
        HeaderAddress.site(try #require(URL(string: text)))
    }

    private func file(_ path: String) -> HeaderAddress {
        HeaderAddress.of(nil, file: URL(fileURLWithPath: path), workspace: workspace, home: home)
    }

    @Test func aSite_showsItsHostAsTheName_andItsPathAsDetail_behindALock() throws {
        let shown = try site("https://github.com/praxis/zen-term/pull/775?tab=files")
        #expect(shown.name == "github.com")
        #expect(shown.detail == "/praxis/zen-term/pull/775?tab=files")
        #expect(shown.folder.isEmpty)
        #expect(shown.glyph == .secure)
        #expect(shown.badge == nil)
    }

    @Test func aSite_dropsALeadingWww_andALoneTrailingSlash() throws {
        let shown = try site("https://www.example.com/")
        #expect(shown.shown == "example.com")
    }

    @Test func loopbackByNumber_readsAsLocalhost_withItsPort_behindAServerGlyph() throws {
        let v4 = try site("http://127.0.0.1:3000/settings")
        #expect(v4.shown == "localhost:3000/settings")
        #expect(v4.glyph == .loopback)
        #expect(v4.badge == nil)
        #expect(try site("http://[::1]:8080/").shown == "localhost:8080")
    }

    @Test func plainHttpOffLoopback_isNotSecure_withNoGlyph() throws {
        let shown = try site("http://example.com")
        #expect(shown.shown == "example.com")
        #expect(shown.glyph == nil)
        #expect(shown.badge == .notSecure)
    }

    @Test func aFileInsideTheWorkspace_showsItsPathFromTheWorkspace() {
        let nested = file("/Users/me/Dev/app/specs/web-pane.md")
        #expect(nested.folder == "specs/")
        #expect(nested.name == "web-pane.md")
        #expect(nested.glyph == nil)
        #expect(file("/Users/me/Dev/app/README.md").shown == "README.md")
    }

    @Test func aFileInATemporaryFolder_showsItsName_withATempBadge() {
        let shown = file("/private/tmp/claude-501/s/3109/scratchpad/hdr/designs.html")
        #expect(shown.shown == "designs.html")
        #expect(shown.badge == .temporary)
        #expect(file("/var/folders/x1/T/report.pdf").badge == .temporary)
    }

    @Test func aFileUnderHome_outsideTheWorkspace_showsHomeAsTilde() {
        let shown = file("/Users/me/Downloads/invoice-2026-11.pdf")
        #expect(shown.folder == "~/Downloads/")
        #expect(shown.name == "invoice-2026-11.pdf")
        #expect(shown.badge == nil)
    }

    @Test func anyOtherFile_showsItsFullPath() {
        #expect(file("/Applications/ZenTerm.app/index.html").shown == "/Applications/ZenTerm.app/index.html")
    }

    @Test func aPathTooLongForItsRoom_keepsItsFirstFolderAndName_andAsManyFoldersBeforeTheNameAsFit() {
        let long = file("/Applications/ZenTerm.app/Contents/Resources/docs/index.html")
        let byCharacter: (String) -> CGFloat = { CGFloat($0.count) }
        #expect(long.fitted(within: 100, measure: byCharacter) == long)
        #expect(long.fitted(within: 35, measure: byCharacter).shown == "/Applications/…/docs/index.html")
        #expect(long.fitted(within: 41, measure: byCharacter).shown == "/Applications/…/Resources/docs/index.html")
        #expect(long.fitted(within: 15, measure: byCharacter).shown == "/…/index.html")
        #expect(long.fitted(within: 4, measure: byCharacter).shown == "index.html")
        let twoFolders = file("/Applications/LongFolder/index.html")
        #expect(twoFolders.fitted(within: 27, measure: byCharacter).shown == "/Applications/…/index.html")
        let oneFolder = file("/Applications/index.html")
        #expect(oneFolder.fitted(within: 15, measure: byCharacter).shown == "/…/index.html")
    }

    @Test func shortFolder_cutsTheMiddle_andKeepsTheFolderNearestTheFile() {
        #expect(file("/Users/me/Dev/other/a.md").shortFolder(within: 32) == "~/Dev/other")
        #expect(file("/Users/me/a.md").shortFolder(within: 32) == "~")
        #expect(file("/a.md").shortFolder(within: 32) == "/")
        #expect(file("/Users/me/Dev/app/a.md").shortFolder(within: 32) == "")
        #expect(file("/tmp/run/a.md").shortFolder(within: 32) == "/tmp/run")
        let deep = file("/Users/me/.gemini/antigravity-cli/brain/b2ba5d85-2c37-4369-9092-d6ff3cbcb6b7/scratch/a.md")
        #expect(deep.shortFolder(within: 32) == "~/.gemini/…/scratch")
        #expect(deep.shortFolder(within: 12) == "~/…/scratch")
        let long = file("/Users/me/feature-zen-1366-prettify-address-picker-rows-and-filter-or/a.md")
        #expect(long.shortFolder(within: 32) == "~/feature-zen-1…ws-and-filter-or")
    }

    @Test func shortSite_dropsALongQuery_thenCutsTheMiddleOfThePath() throws {
        #expect(try site("https://a.com/s?q=cat#top").shortSite(within: 32) == "a.com/s?q=cat#top")
        #expect(
            try site("https://docs.github.com/en/actions/reference/workflows/syntax?tool=cli").shortSite(within: 32)
                == "docs.github.com/…/syntax")
        #expect(
            try site("https://docs.example.com/getting-started-with-the-api").shortSite(within: 32)
                == "docs.example.com/getting…the-api")
        #expect(
            try site("https://nytimes.com/2026/12/a-very-long-slug-that-goes-on.html").shortSite(within: 32)
                == "nytimes.com/…/a-very-l…s-on.html")
        #expect(
            try site("http://localhost:3000/#/settings/machines/air-in-the-office?tab=1").shortSite(within: 40)
                == "localhost:3000/…/air-in-the-office")
        #expect(
            try site("https://preview-environment.example.com/documentation/alpha").shortSite(within: 40)
                == "preview-environment.example.com/…/alpha")
        #expect(try site("https://my-app-git-feature-team-preview.vercel.app/").shortSite(within: 32).count == 32)
    }

    @Test(arguments: [24, 40])
    func shortFile_fitsTheLimit_andKeepsBothEndsOfALongName(limit: Int) {
        let folder = "/Users/me/.gemini/antigravity-cli/brain/scratch/"
        let inside = "docs/notes-on-a-choice.md"
        #expect(file("/Users/me/Dev/app/" + inside).shortFile(within: inside.count) == inside)
        for name in ["a.md", "eng-10904-postmortem.html", "outside-readers-instructions-for-the-review.html"] {
            let short = file(folder + name).shortFile(within: limit)
            #expect(short.count <= limit)
            #expect(short.hasSuffix(String(name.suffix(4))))
        }
        #expect(
            file(folder + "eng-10904-postmortem.html").shortFile(within: 40) == "~/…/scratch/eng-10904-postmortem.html")
    }

    @Test func editing_holdsTheFullAddress() throws {
        #expect(try site("https://www.example.com/").full == "https://www.example.com/")
        #expect(file("/Users/me/Dev/app/specs/web-pane.md").full == "/Users/me/Dev/app/specs/web-pane.md")
    }

    @MainActor @Test func aFilesTitleThatIsItsName_givesTheRowToTheAddress_andAnyOtherTitleStays() {
        let path = URL(fileURLWithPath: "/Users/me/Dev/app/specs/web-pane.md")
        let repeated = PaneCanvasController.pageHeaderContent(
            title: "web-pane.md", url: nil, file: path, workspace: workspace)
        #expect(repeated.name.isEmpty)
        let titled = PaneCanvasController.pageHeaderContent(
            title: "Web pane", url: nil, file: path, workspace: workspace)
        #expect(titled.name == "Web pane")
    }

    @MainActor @Test func aFilesTitleThatStartsWithItsName_givesWay_andOneThatNamesItLaterStays() throws {
        let image = URL(fileURLWithPath: "/Users/me/Dev/app/docs/screenshot.png")
        let sized = PaneCanvasController.pageHeaderContent(
            title: "screenshot.png 644×900 pixels", url: nil, file: image, workspace: workspace)
        #expect(sized.name.isEmpty)
        let later = PaneCanvasController.pageHeaderContent(
            title: "Notes on screenshot.png", url: nil, file: image, workspace: workspace)
        #expect(later.name == "Notes on screenshot.png")
        let site = try #require(URL(string: "https://example.com/news"))
        let hosted = PaneCanvasController.pageHeaderContent(
            title: "example.com news", url: site, file: nil, workspace: workspace)
        #expect(hosted.name == "example.com news", "a site's title that starts with its host stays")
    }

    @MainActor @Test func aSitesTitleThatIsOnlyItsHost_givesTheRowToTheAddress_andARealTitleStays() throws {
        let loopback = try #require(URL(string: "http://127.0.0.1:60107/nothing/here"))
        let untitled = PaneCanvasController.pageHeaderContent(
            title: "127.0.0.1", url: loopback, file: nil, workspace: workspace)
        #expect(untitled.name.isEmpty)
        #expect(untitled.address?.shown == "localhost:60107/nothing/here")
        let titled = PaneCanvasController.pageHeaderContent(
            title: "Settings", url: loopback, file: nil, workspace: workspace)
        #expect(titled.name == "Settings")
    }
}
