import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageLinksTests {
    private func links(_ body: String) async throws -> [PageLink] {
        let fixture = try await PageFixture("<html><body>\(body)</body></html>")
        defer { fixture.end() }
        return try await fixture.page.links(within: 5)
    }

    @Test func listsLinksInDocumentOrderWithAbsoluteURLs() async throws {
        let found = try await links(
            """
            <a href="b.html">  Second
               page </a><p><a href="https://example.com/a">First</a></p>
            """)
        #expect(found.map(\.text) == ["Second page", "First"])
        #expect(found.first?.url.hasPrefix("file:///") == true)
        #expect(found.first?.url.hasSuffix("/b.html") == true)
        #expect(found.last?.url == "https://example.com/a")
    }

    @Test func skipsLinksThatDoNotRender() async throws {
        let found = try await links(
            """
            <a href="https://example.com/none" style="display:none">None</a>
            <a href="https://example.com/hidden" style="visibility:hidden">Hidden</a>
            <div style="display:none"><a href="https://example.com/inside">Inside</a></div>
            <a href="https://example.com/shown">Shown</a>
            """)
        #expect(found.map(\.url) == ["https://example.com/shown"])
    }

    @Test func skipsLinksThatDoNotLoadInAPane() async throws {
        let found = try await links(
            """
            <a href="javascript:void(0)">Script</a>
            <a href="mailto:someone@example.com">Mail</a>
            <a href="https://example.com/">Site</a>
            """)
        #expect(found.map(\.text) == ["Site"])
    }

    @Test func anImageLinkTakesItsAltText() async throws {
        let found = try await links(
            #"<a href="https://example.com/"><img alt="Home" width="10" height="10" src="data:,"></a>"#)
        #expect(found == [PageLink(text: "Home", url: "https://example.com/")])
    }
}
