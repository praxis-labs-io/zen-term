import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageVisitStateTests {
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
}
