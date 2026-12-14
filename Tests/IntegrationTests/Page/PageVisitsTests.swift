import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageVisitsTests {
    // A native app's login callback has a scheme no web pane loads, so the page never commits it.
    @Test func aPageRecordsACallbackItCannotLoad() async throws {
        let site = try await LoopbackSite([
            "/login": .init(status: 200, html: "<script>location = 'zenterm-test://callback?code=42'</script>")
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }
        page.load(site.url("/login"))
        _ = await page.settled(within: 5)

        let callback = try #require(URL(string: "zenterm-test://callback?code=42"))
        #expect(await page.visits.wait(containing: "zenterm-test://callback", within: 5) == .reached(callback))
    }

    // A single-page app moves to its callback route without a load.
    @Test func aPageRecordsAURLItsScriptPushes() async throws {
        let site = try await LoopbackSite([
            "/app": .init(status: 200, html: "<script>history.pushState({}, '', '/app/callback')</script>")
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }
        page.load(site.url("/app"))
        _ = await page.settled(within: 5)

        #expect(await page.visits.wait(containing: "/app/callback", within: 5) == .reached(site.url("/app/callback")))
    }
}
