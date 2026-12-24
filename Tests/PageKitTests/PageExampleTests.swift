#if DEBUG
    import Foundation
    import Testing
    import ZenTermTestSupport

    @testable import PageKit

    @Suite(.leakChecked)
    @MainActor
    struct PageExampleTests {
        @Test func onlyTheInitialDocumentCanNavigate() {
            let example = PageExample(Data(), markdown: nil)
            for address in ["https://example.org", "file:///etc/hosts", "zen-example://bundle/other"] {
                #expect(!example.admit(URL(string: address), mainFrame: true, download: false))
            }
            #expect(!example.admit(example.url, mainFrame: false, download: false))
            #expect(!example.admit(example.url, mainFrame: true, download: true))
            #expect(example.admit(example.url, mainFrame: true, download: false))
            #expect(!example.admit(example.url, mainFrame: true, download: false))
        }
    }
#endif
