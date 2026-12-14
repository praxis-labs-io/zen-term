import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageOverflowTests {
    private static let pane = NSSize(width: 400, height: 300)

    private func overflow(_ body: String) async throws -> PageOverflow? {
        let fixture = try await PageFixture(
            #"<!doctype html><html><body style="margin:0">\#(body)</body></html>"#, size: Self.pane)
        defer { fixture.end() }
        return try await fixture.page.sidewaysOverflow(within: 5)
    }

    @Test func aDocumentWiderThanItsViewportReportsBothWidths() async throws {
        let found = try await overflow(#"<div style="width:429px;height:10px"></div>"#)
        #expect(found == PageOverflow(documentWidth: 429, viewportWidth: 400))
    }

    @Test func aDocumentThatFitsReportsNothing() async throws {
        let found = try await overflow(#"<div style="width:100%;height:10px"></div><p>Fits</p>"#)
        #expect(found == nil)
    }
}
