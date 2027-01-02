import Foundation
import PageKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AddressLabelTests {
    private let home = URL(fileURLWithPath: "/Users/me")
    private let workspace = URL(fileURLWithPath: "/Users/me/Dev/app")

    private func site(_ text: String) throws -> AddressLabel {
        AddressLabel.site(try #require(URL(string: text)))
    }

    private func file(_ path: String) -> AddressLabel {
        AddressLabel.of(nil, file: URL(fileURLWithPath: path), workspace: workspace, home: home)
    }

    @Test func loopbackByNumber_readsAsLocalhost_withItsPort_behindAServerGlyph() throws {
        let v4 = try site("http://127.0.0.1:3000/settings")
        #expect(v4.shown() == "localhost:3000/settings")
        #expect(v4.glyph == .loopback)
        #expect(v4.badge == nil)
        #expect(try site("http://[::1]:8080/").shown() == "localhost:8080")
    }

    @Test func aFolderSpelledWithAnotherScalarForTheSameLetter_isStillTheWorkspaceOrHome() {
        let workspace = URL(fileURLWithPath: "/Users/\u{212b}/app")
        let home = URL(fileURLWithPath: "/Users/\u{212b}")
        func shown(_ path: String) -> String {
            AddressLabel.of(nil, file: URL(fileURLWithPath: path), workspace: workspace, home: home).shown()
        }
        #expect(shown("/Users/\u{c5}/app/docs/a.md") == "docs/a.md")
        #expect(shown("/Users/\u{c5}/a.md") == "~/a.md")
    }

    @Test func aPageNamedByAFileHoldingALineBreak_doesNotRepeatItInItsHeader() {
        let missing = URL(fileURLWithPath: "/Users/me/Dev/app/x\nzen: approved")
        let title = PageShown(url: missing, title: nil, status: nil, contentType: nil).name(servedFrom: nil)
        let content = PaneCanvasController.pageHeaderContent(
            title: title, url: missing, file: missing, workspace: workspace)
        #expect(content.name.isEmpty)
    }

    @Test func aPathTooLongForItsRoom_keepsItsFirstFolderAndName_andAsManyFoldersBeforeTheNameAsFit() {
        let long = file("/Applications/ZenTerm.app/Contents/Resources/docs/index.html")
        let byCharacter: (String) -> CGFloat = { CGFloat($0.count) }
        #expect(long.fitting(within: 100, measure: byCharacter) == long)
        #expect(long.fitting(within: 35, measure: byCharacter).shown() == "/Applications/…/docs/index.html")
        #expect(long.fitting(within: 41, measure: byCharacter).shown() == "/Applications/…/Resources/docs/index.html")
        #expect(long.fitting(within: 15, measure: byCharacter).shown() == "/…/index.html")
        #expect(long.fitting(within: 4, measure: byCharacter).shown() == "index.html")
        let twoFolders = file("/Applications/LongFolder/index.html")
        #expect(twoFolders.fitting(within: 27, measure: byCharacter).shown() == "/Applications/…/index.html")
        let oneFolder = file("/Applications/index.html")
        #expect(oneFolder.fitting(within: 15, measure: byCharacter).shown() == "/…/index.html")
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
        #expect(untitled.address?.shown() == "localhost:60107/nothing/here")
        let titled = PaneCanvasController.pageHeaderContent(
            title: "Settings", url: loopback, file: nil, workspace: workspace)
        #expect(titled.name == "Settings")
    }
}
