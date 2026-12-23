import AgentSetup
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AgentOptInTests {
    private final class FakeSetup {
        typealias Outcome = Result<AgentSetupState, AgentSetupError>
        var states: [ManagedAgent: Outcome] = [:]
        var outcomes: [ManagedAgent: Outcome] = [:]
        var holdsReads = false
        var holdsConnects = false
        private(set) var reads: [ManagedAgent] = []
        private(set) var connects: [ManagedAgent] = []
        private(set) var resumed: [Bool] = []
        private var held: [() -> Void] = []

        var setup: AgentOptIn.Setup {
            AgentOptIn.Setup(
                read: { [self] agent, complete in
                    reads.append(agent)
                    let outcome = states[agent] ?? .success(.notInstalled)
                    holdsReads ? held.append { complete(outcome) } : complete(outcome)
                },
                connect: { [self] agent, resuming, complete in
                    connects.append(agent)
                    resumed.append(resuming)
                    let outcome = outcomes[agent] ?? .success(.current)
                    holdsConnects ? held.append { complete(outcome) } : complete(outcome)
                })
        }

        func release() {
            let ready = held
            held = []
            for complete in ready { complete() }
        }
    }

    private static let error = AgentSetupError(message: "Couldn't write settings.json")
    private let fake = FakeSetup()
    private let optIn: AgentOptIn
    private let navigation = OnboardingNavigation()

    init() {
        optIn = AgentOptIn(setup: fake.setup)
        while navigation.screen != .connect { navigation.send(.advance) }
        optIn.begin {}
    }

    private func send(_ action: OnboardingNavigation.Action) {
        optIn.handle(action) { [navigation] in navigation.send($0) }
    }

    @Test func enteringReadsEveryAgentAndConnectsNone() {
        #expect(fake.reads == ManagedAgent.allCases)
        #expect(fake.connects.isEmpty)
        for agent in ManagedAgent.allCases { #expect(!optIn.isSelected(agent)) }
        #expect(optIn.finalAction == .init(title: "Start Using ZenTerm"))
    }

    @Test func nothingSelectedLeavesWithoutConnecting() {
        send(.skip)
        #expect(navigation.exit == nil)
        send(.advance)
        #expect(navigation.exit == .finished)
        #expect(fake.connects.isEmpty)
    }

    @Test func skippingAnEarlierStepLeavesStagedChoicesUnapplied() {
        optIn.select(.claude, true)
        send(.back)
        optIn.end()
        navigation.send(.skip)
        #expect(navigation.exit == .skipped)
        #expect(fake.connects.isEmpty)
    }

    @Test(arguments: [AgentSetupState.outdated, .edited, .newer, .conflict, .current])
    func anExistingIntegrationIsNeverScheduled(state: AgentSetupState) {
        fake.states[.claude] = .success(state)
        optIn.begin {}
        optIn.select(.claude, true)
        #expect(optIn.status(of: .claude) == .existing(state))
        #expect(!optIn.metConflict(.claude))
        #expect(!optIn.isSelected(.claude))
        send(.advance)
        #expect(navigation.exit == .finished)
        #expect(fake.connects.isEmpty)
    }

    @Test func anUnreadableSetupCannotBeSelected() {
        fake.states[.claude] = .failure(Self.error)
        optIn.begin {}
        optIn.select(.claude, true)
        #expect(optIn.status(of: .claude) == .unreadable(Self.error.message))
        #expect(!optIn.isSelected(.claude))
    }

    @Test func backKeepsStagedChoicesThroughAFreshRead() {
        optIn.select(.pi, true)
        send(.back)
        #expect(navigation.screen == .pages)
        optIn.end()
        fake.holdsReads = true
        navigation.send(.advance)
        optIn.begin {}
        #expect(optIn.isSelected(.pi))
        fake.release()
        #expect(optIn.isSelected(.pi))
        #expect(!optIn.isSelected(.claude))
        #expect(fake.connects.isEmpty)
    }

    @Test func confirmingConnectsOnlyWhatIsStillSelected() {
        optIn.select(.claude, true)
        optIn.select(.pi, true)
        optIn.select(.claude, false)
        #expect(optIn.finalAction == .init(title: "Connect and Start Using ZenTerm"))
        send(.advance)
        #expect(fake.connects == [.pi])
        #expect(navigation.exit == .finished)
    }

    @Test func aPendingConnectionIgnoresEveryOtherAction() {
        fake.holdsConnects = true
        optIn.select(.claude, true)
        send(.advance)
        #expect(!optIn.finalAction.isEnabled)
        send(.advance)
        send(.back)
        send(.skip)
        optIn.select(.pi, true)
        #expect(navigation.screen == .connect)
        #expect(navigation.exit == nil)
        fake.release()
        #expect(fake.connects == [.claude])
        #expect(navigation.exit == .finished)
    }

    @Test(arguments: [AgentSetupState.outdated, .edited, .newer, .conflict])
    func aConflictFoundOnConfirmStaysToShowItThenLetsThePersonLeave(state: AgentSetupState) {
        fake.outcomes[.claude] = .success(state)
        optIn.select(.claude, true)
        send(.advance)
        #expect(navigation.exit == nil)
        #expect(optIn.status(of: .claude) == .existing(state))
        #expect(optIn.metConflict(.claude))
        #expect(optIn.finalAction == .init(title: "Start Using ZenTerm"))
        send(.advance)
        #expect(navigation.exit == .finished)
        #expect(fake.connects == [.claude])
    }

    @Test func retryConnectsOnlyTheFailure() {
        fake.outcomes[.pi] = .failure(Self.error)
        for agent in ManagedAgent.allCases { optIn.select(agent, true) }
        send(.advance)
        #expect(fake.connects == [.claude, .pi, .agy])
        #expect(navigation.exit == nil)
        #expect(optIn.status(of: .claude) == .existing(.current))
        #expect(optIn.status(of: .pi) == .failed(Self.error.message))
        #expect(optIn.status(of: .agy) == .existing(.current))
        #expect(optIn.finalAction == .init(title: "Try Again", offersExit: true))
        fake.outcomes[.pi] = nil
        send(.advance)
        #expect(fake.connects == [.claude, .pi, .agy, .pi])
        #expect(fake.resumed == [false, false, false, true])
        #expect(navigation.exit == .finished)
    }

    @Test func aFailureCanBeLeftWithoutARetry() {
        fake.outcomes[.pi] = .failure(Self.error)
        optIn.select(.pi, true)
        send(.advance)
        send(.skip)
        #expect(navigation.exit == .finished)
        #expect(fake.connects == [.pi])
    }

    @Test func addingAnAgentBesideAFailureNamesTheConnection() {
        fake.outcomes[.pi] = .failure(Self.error)
        optIn.select(.pi, true)
        send(.advance)
        optIn.select(.claude, true)
        #expect(optIn.finalAction == .init(title: "Connect", offersExit: true))
        optIn.select(.claude, false)
        optIn.select(.pi, false)
        #expect(optIn.status(of: .pi) == .available)
        #expect(optIn.finalAction == .init(title: "Start Using ZenTerm"))
    }

    @Test func aFailureStaysRetryableAcrossBackUntilTheRetrySucceeds() {
        fake.outcomes[.claude] = .failure(Self.error)
        optIn.select(.claude, true)
        send(.advance)
        for state in [AgentSetupState.notInstalled, .edited, .current] {
            fake.states[.claude] = .success(state)
            optIn.begin {}
            #expect(optIn.status(of: .claude) == .failed(Self.error.message))
            #expect(optIn.isSelected(.claude))
        }
        fake.outcomes[.claude] = nil
        send(.advance)
        #expect(fake.resumed == [false, true])
        #expect(navigation.exit == .finished)
    }

    @Test func aFailureReselectedAfterBackStillResumes() {
        fake.outcomes[.claude] = .failure(Self.error)
        optIn.select(.claude, true)
        send(.advance)
        optIn.select(.claude, false)
        fake.states[.claude] = .success(.edited)
        optIn.begin {}
        #expect(!optIn.isSelected(.claude))
        fake.outcomes[.claude] = nil
        optIn.select(.claude, true)
        send(.advance)
        #expect(fake.resumed == [false, true])
        #expect(navigation.exit == .finished)
    }

    @Test func aDeselectedFailureConnectedElsewhereReadsAsExisting() {
        fake.outcomes[.claude] = .failure(Self.error)
        optIn.select(.claude, true)
        send(.advance)
        optIn.select(.claude, false)
        fake.states[.claude] = .success(.current)
        optIn.begin {}
        #expect(optIn.status(of: .claude) == .existing(.current))
    }

    @Test func aSetupReplacedAfterAFailureIsNoLongerRetried() {
        fake.outcomes[.claude] = .failure(Self.error)
        optIn.select(.claude, true)
        send(.advance)
        fake.states[.claude] = .success(.newer)
        optIn.begin {}
        #expect(optIn.status(of: .claude) == .existing(.newer))
        #expect(!optIn.isSelected(.claude))
        fake.states[.claude] = .success(.notInstalled)
        optIn.begin {}
        #expect(optIn.status(of: .claude) == .available)
    }

    @Test func leavingPartwayConnectsNothingMore() {
        fake.holdsConnects = true
        optIn.select(.claude, true)
        optIn.select(.pi, true)
        send(.advance)
        optIn.end()
        fake.release()
        #expect(fake.connects == [.claude])
        #expect(navigation.exit == nil)
    }

    @Test func aReadThatLandsLateKeepsTheConnectionResult() {
        fake.holdsReads = true
        optIn.begin {}
        fake.outcomes[.pi] = .failure(Self.error)
        optIn.select(.claude, true)
        optIn.select(.pi, true)
        send(.advance)
        fake.release()
        #expect(optIn.status(of: .claude) == .existing(.current))
        #expect(optIn.status(of: .pi) == .failed(Self.error.message))
        #expect(optIn.status(of: .agy) == .available)
    }
}
