import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageFailureCopyTests {
    @Test func aRefusedDevServerNamesItsPort() throws {
        let url = try #require(URL(string: "http://team.localhost:3000/"))
        let copy = PageFailureCopy(PageFailure(url: url, code: .cannotConnectToHost, message: "system words"))
        #expect(copy.title == "Can't Connect")
        #expect(copy.message == "Nothing is listening on team.localhost:3000. Start its server, then reload.")
    }

    @Test func anErrorWithNoCopyOfItsOwnNamesTheSiteNotTheSystemsWording() throws {
        let url = try #require(URL(string: "http://example.com/"))
        let copy = PageFailureCopy(
            PageFailure(url: url, code: .appTransportSecurityRequiresSecureConnection, message: "system words"))
        #expect(copy.title == "Page Didn't Load")
        #expect(copy.message == "ZenTerm couldn't load example.com.")
    }

    @Test func aServedFileNamesTheFileNotTheServersAddress() {
        let file = URL(fileURLWithPath: "/tmp/site/report.html")
        let copy = PageFailureCopy(PageFailure(url: file, code: .cannotConnectToHost, message: "system words"))
        #expect(copy.message == "ZenTerm couldn't show report.html.")
    }

    @Test func aFailureOfZenTermsOwnKeepsItsMessage() {
        let copy = PageFailureCopy(PageFailure(url: nil, code: nil, message: "The machine has no ssh login."))
        #expect(copy.message == "The machine has no ssh login.")
    }
}
