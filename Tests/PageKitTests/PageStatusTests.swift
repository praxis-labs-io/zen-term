import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageStatusTests {
    @Test func aLoadReportsItsMainDocumentsStatus_andAHistoryMoveTheStatusOfThePageItShows() async throws {
        let site = try await LoopbackSite([
            "/missing": .init(status: 404, html: "<title>Gone</title><p>Not found</p>"),
            "/docs": .init(status: 200, html: "<title>Docs</title><p>Docs</p>"),
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }

        page.load(site.url("/missing"))
        let missing = await page.settled(within: 5)
        page.load(site.url("/docs"))
        let docs = await page.settled(within: 5)
        page.goBack()
        let back = await page.settled(within: 5)

        #expect(missing.error == nil)
        #expect(missing.status == 404)
        #expect(docs.status == 200)
        #expect(back.status == 404)
    }

    @Test func aFileHasNoStatus() async throws {
        let fixture = try await PageFixture("<p>Local</p>")
        defer { fixture.end() }
        #expect(await fixture.page.settled(within: 5).status == nil)
    }
}
