import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageVisitsTests {
    @Test func aWaitAnswersTheFirstURLThatHoldsItsText_whetherItCameBeforeOrAfter() async throws {
        let visits = PageVisits()
        visits.record(try #require(URL(string: "https://login.example.com/")))
        let early = try #require(URL(string: "http://localhost:8765/callback?code=1"))
        visits.record(early)
        #expect(await visits.wait(containing: "/callback", within: 5) == .reached(early))

        let later = try #require(URL(string: "http://localhost:8765/done"))
        async let waited = visits.wait(containing: "/done", within: 5)
        await Task.yield()
        visits.record(later)
        #expect(await waited == .reached(later))
    }

    @Test func endingAnswersAWaitInFlightAndEveryLaterOne() async {
        let visits = PageVisits()
        async let waited = visits.wait(containing: "/callback", within: 5)
        await Task.yield()
        visits.end()
        #expect(await waited == .ended)
        #expect(await visits.wait(containing: "/callback", within: 5) == .ended)
    }

    @Test func cancellingAWaitAnswersWithoutEndingThePage() async throws {
        let visits = PageVisits()
        let cancelled = Task { await visits.wait(containing: "/callback", within: 5) }
        await Task.yield()
        cancelled.cancel()
        #expect(await cancelled.value == .cancelled)

        let callback = try #require(URL(string: "https://example.com/callback"))
        visits.record(callback)
        #expect(await visits.wait(containing: "/callback", within: 5) == .reached(callback))
    }

    @Test func aPageRecordsAPageItGoesToOnItsOwn() async throws {
        let site = try await LoopbackSite([
            "/login": .init(status: 200, html: "<title>Login</title><script>location = '/done'</script>"),
            "/done": .init(status: 200, html: "<title>Done</title><p>Done</p>"),
        ])
        defer { site.stop() }
        let page = PageSurface()
        defer { page.end() }
        page.load(site.url("/login"))
        _ = await page.settled(within: 5)

        #expect(await page.visits.wait(containing: "/done", within: 5) == .reached(site.url("/done")))
    }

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
