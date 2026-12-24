import AgentSetup
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
final class AgentSetupOfferTests {
    private var checks: [AgentSetupOffer.StartupCompletion] = []

    @Test func aFailedCheckRetriesOnTheNextStart() throws {
        let offer = try makeOffer()
        var shown: [AgentCodeSetup.Startup] = []
        offer.started(.claude) { shown.append($0) }
        let fail = try takeCheck()
        fail(.failure(AgentSetupError(message: "Could not read settings")))
        #expect(shown.isEmpty)

        offer.started(.claude) { shown.append($0) }
        let succeed = try takeCheck()
        succeed(.success(.notInstalled))
        #expect(shown == [.notInstalled])

        offer.started(.claude) { shown.append($0) }
        #expect(checks.isEmpty)
    }

    @Test func aVisitBlocksStartupWritesAndLateOffersButNotTheNextStart() throws {
        let offer = try makeOffer()
        offer.started(.claude) { _ in Issue.record("Late offer during onboarding") }
        let pending = try takeCheck()
        offer.isPaused = true
        pending(.success(.notInstalled))
        offer.started(.pi) { _ in Issue.record("Offer during onboarding") }
        #expect(checks.isEmpty)
        offer.isPaused = false
        offer.started(.claude) { _ in }
        offer.started(.pi) { _ in }
        #expect(checks.count == 2)
    }

    @Test func duplicateStartsDoNotStartAnotherCheck() throws {
        let offer = try makeOffer()
        var shown: [AgentCodeSetup.Startup] = []
        offer.started(.claude) { shown.append($0) }
        offer.started(.claude) { _ in Issue.record("Duplicate start showed the offer") }

        try #require(checks.count == 1)
        let succeed = try takeCheck()
        succeed(.success(.notInstalled))
        #expect(shown == [.notInstalled])
    }

    private func makeOffer() throws -> AgentSetupOffer {
        AgentSetupOffer(defaults: try TemporaryDefaults.make()) { [weak self] _, completion in
            self?.checks.append(completion)
        }
    }

    private func takeCheck() throws -> AgentSetupOffer.StartupCompletion {
        let completion = checks.popLast()
        return try #require(completion)
    }
}
