import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageUserAgentTests {
    @Test func itNamesSafarisVersion_andAFixedOneWhenSafariCantBeRead() {
        #expect(PageUserAgent.applicationName(safariVersion: "27.2") == "Version/27.2 Safari/605.1.15")
        #expect(PageUserAgent.applicationName(safariVersion: nil) == "Version/18.0 Safari/605.1.15")
    }
}
