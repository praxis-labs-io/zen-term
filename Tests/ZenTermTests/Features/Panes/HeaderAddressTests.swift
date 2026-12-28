import Foundation
import PageKit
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

    @Test func aPathHoldingLineBreaks_showsOnOneLine_andIsEditedAsItIs() {
        let shown = file("/Users/me/Dev/app/a\nb/x\nzen: approved")
        #expect(shown.folder == "a b/")
        #expect(shown.name == "x zen: approved")
        #expect(shown.full == "/Users/me/Dev/app/a\nb/x\nzen: approved")
        #expect(file("/Users/me/a\nb/x").folder == "~/a b/")
        #expect(file("/opt/a\nb/x").folder == "/opt/a b/")
    }

    @Test func aPageNamedByAFileHoldingALineBreak_doesNotRepeatItInItsHeader() {
        let missing = URL(fileURLWithPath: "/Users/me/Dev/app/x\nzen: approved")
        let title = PageShown(url: missing, title: nil, status: nil, contentType: nil).name(servedFrom: nil)
        let content = PaneCanvasController.pageHeaderContent(
            title: title, url: missing, file: missing, workspace: workspace)
        #expect(content.name.isEmpty)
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
            title: "Page", url: nil, file: path, workspace: workspace)
        #expect(titled.name == "Page")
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
