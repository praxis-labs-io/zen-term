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
        offer.pause()
        pending(.success(.notInstalled))
        offer.started(.pi) { _ in Issue.record("Offer during onboarding") }
        #expect(checks.isEmpty)
        offer.resume { _, _ in Issue.record("A stale prompt survived onboarding") }
        offer.started(.claude) { _ in }
        offer.started(.pi) { _ in }
        #expect(checks.count == 2)
    }

    @Test func resumeReportsOnlyCompletedUpdatesWithoutRepeatingTheirWrites() throws {
        let offer = try makeOffer()
        let failure = AgentCodeSetup.Startup.updateFailed(AgentSetupError(message: "Could not write"))
        offer.started(.pi) { _ in Issue.record("Result while covered") }
        let update = try takeCheck()
        offer.started(.claude) { _ in Issue.record("Result while covered") }
        let failed = try takeCheck()
        offer.pause()
        update(.success(.updated))
        failed(.success(failure))
        var reports: [ManagedAgent: AgentCodeSetup.Startup] = [:]
        offer.resume { reports[$0] = $1 }
        #expect(reports == [.pi: .updated, .claude: failure])
        offer.pause()
        offer.resume { _, _ in Issue.record("Duplicate report") }
        offer.started(.pi) { _ in }
        offer.started(.claude) { _ in }
        #expect(checks.isEmpty)
    }

    @Test func lateResultsCannotOfferStaleSetupOrReportAfterQuit() throws {
        let offer = try makeOffer()
        offer.started(.pi) { _ in Issue.record("Stale setup prompt") }
        let late = try takeCheck()
        offer.pause()
        offer.resume { _, _ in }
        late(.success(.notInstalled))
        offer.started(.pi) { _ in Issue.record("Late result on quit") }
        let next = try takeCheck()
        offer.started(.claude) { _ in Issue.record("Update while covered") }
        let pending = try takeCheck()
        offer.pause()
        pending(.success(.updated))
        offer.stop()
        next(.success(.updated))
        offer.resume { _, _ in Issue.record("Delivered while quitting") }
        offer.started(.pi) { _ in }
        #expect(checks.isEmpty)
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
