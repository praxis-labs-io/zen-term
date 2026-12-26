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

    @Test(arguments: ["", " ", "\n\u{00A0} "])
    func aBlankTitleIsNone(_ title: String) {
        #expect(PageShown(url: page.url, title: title, status: 200, contentType: nil).title == nil)
    }

    @Test(arguments: [
        (nil, ""), ("about:blank", ""), ("https://example.com/docs", "example.com"),
        ("file:///tmp/notes.html", "notes.html"),
    ])
    func anAddressNamesItsHostOrFile(_ address: String?, _ name: String) {
        let shown = PageShown(url: address.flatMap { URL(string: $0) }, title: nil, status: nil, contentType: nil)
        #expect(shown.addressName == name)
    }

    @Test func noFailureShowsThePage() {
        #expect(page.covered(by: nil) == page)
    }
}
