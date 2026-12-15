import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageMarkdownRelayTests {
    private typealias Request = PageMarkdownRelay.Request

    @Test func theRendererAsksForMermaidOrReportsAFailure() {
        #expect(Request(["load": "mermaid"]) == .mermaid)
        let failure = Request(["error": "Parse error", "source": "a.md:3"])
        #expect(failure == .failure(text: "Parse error", source: "a.md:3"))
        #expect(Request(["load": "other"]) == nil)
        #expect(Request("mermaid") == nil)
    }
}
