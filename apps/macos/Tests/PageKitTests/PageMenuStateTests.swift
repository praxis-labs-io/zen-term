import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageMenuStateTests {
    private static let web = URL(string: "https://example.com/docs")!
    private static let loopback = URL(string: "http://localhost:3000/")!
    private static let file = URL(fileURLWithPath: "/notes/plan.md")

    @Test func backAndForwardShowOnlyWhereTheyLead() {
        #expect(PageMenuState().actions == [.reload])
        #expect(PageMenuState(canGoBack: true, canGoForward: true).actions == [.back, .forward, .reload])
    }

    @Test(arguments: [PageLinkDestination.newTab, .newPaneRight])
    func aWebLinkOpensWhereItWasSent(_ destination: PageLinkDestination) {
        let state = PageMenuState(address: Self.loopback)
        #expect(state.outcome(of: .open(destination), link: Self.web) == .open(Self.web, destination))
    }

    @Test func aFileLinkOpensOnlyFromAFilesPage() {
        let filePage = PageMenuState(address: Self.loopback, file: Self.file)
        #expect(filePage.outcome(of: .open(.newTab), link: Self.file) == .open(Self.file, .newTab))
        #expect(filePage.outcome(of: .browser, link: Self.file) == .browser(Self.file))
        let sitePage = PageMenuState(address: Self.web)
        #expect(sitePage.outcome(of: .open(.newTab), link: Self.file) == .refused)
        #expect(sitePage.outcome(of: .browser, link: Self.file) == .refused)
    }

    @Test(arguments: [loopback, file])
    func anotherMachinesAddressNeverReachesTheBrowserHere(_ link: URL) {
        let state = PageMenuState(address: Self.web, file: Self.file, isOnAnotherMachine: true)
        #expect(state.outcome(of: .browser, link: link) == .refused)
        #expect(state.outcome(of: .open(.newTab), link: link) == .open(link, .newTab))
    }

    @Test(arguments: ["mailto:a@b.c", "javascript:void(0)", "blob:https://example.com/1", "data:text/html,hi"])
    func aLinkNoOtherPageCanLoadIsRefused(_ text: String) throws {
        let link = try #require(URL(string: text))
        let state = PageMenuState(address: Self.web)
        #expect(state.outcome(of: .open(.newTab), link: link) == .refused)
        #expect(state.outcome(of: .browser, link: link) == .refused)
    }

    @Test(arguments: [
        ("https://example.com/a.zip", true), ("blob:https://example.com/1", true), ("mailto:a@b.c", false),
        ("javascript:void(0)", false),
    ])
    func onlyWhatHoldsAFileDownloads(_ text: String, _ downloads: Bool) throws {
        let link = try #require(URL(string: text))
        #expect(
            PageMenuState(address: Self.web).outcome(of: .download, link: link) == (downloads ? .download : .refused))
    }
}
