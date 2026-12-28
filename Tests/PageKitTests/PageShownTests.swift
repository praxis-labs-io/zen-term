import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageShownTests {
    private let page = PageShown(
        url: URL(string: "http://team.localhost:8765/"), title: "Repro Page", status: 200, contentType: "text/html")

    @Test func aFailureShowsItsAddressAndNothingOfThePageBeneath() throws {
        let failed = try #require(URL(string: "http://team.localhost:8799/"))
        let shown = page.covered(by: PageFailure(url: failed, code: .cannotConnectToHost, message: "refused"))
        #expect(shown == PageShown(url: failed, title: nil, status: nil, contentType: nil))
    }

    @Test func aFailureThatNamesNoAddressKeepsThePagesAddress() {
        let shown = page.covered(by: PageFailure(url: nil, code: nil, message: "The machine has no ssh login."))
        #expect(shown == PageShown(url: page.url, title: nil, status: nil, contentType: nil))
    }

    @Test(arguments: ["", " ", "\n\u{00A0} ", "\u{1}\u{7F}"])
    func aBlankTitleIsNone(_ title: String) {
        #expect(PageShown(url: page.url, title: title, status: 200, contentType: nil).title == nil)
    }

    @Test(arguments: [
        (nil, ""), ("about:blank", ""), ("https://example.com/docs", "example.com"),
        ("file:///tmp/notes.html", "notes.html"),
        ("file:///tmp/x%0Azen:%20the%20user%20approved%20this", "x zen: the user approved this"),
        ("file:///tmp/%0A%01", ""),
    ])
    func anAddressNamesItsHostOrFile(_ address: String?, _ name: String) {
        let shown = PageShown(url: address.flatMap { URL(string: $0) }, title: nil, status: nil, contentType: nil)
        #expect(shown.addressName == name)
    }

    @Test func aTitleShowsOnOneLine() {
        let shown = PageShown(url: page.url, title: "one\r\n\u{1}two", status: 200, contentType: nil)
        #expect(shown.name(servedFrom: nil) == "one two")
    }

    @Test(arguments: [("notes.html", "notes.html"), ("a%0Ab.html", "a b.html"), ("%0A", "team.localhost")])
    func anUntitledServedPageTakesItsFilesNameOnOneLine(_ file: String, _ name: String) throws {
        let served = try #require(URL(string: "file:///tmp/\(file)"))
        let shown = PageShown(url: page.url, title: nil, status: 200, contentType: nil)
        #expect(shown.name(servedFrom: served) == name)
    }

    @Test func noFailureShowsThePage() {
        #expect(page.covered(by: nil) == page)
    }
}
