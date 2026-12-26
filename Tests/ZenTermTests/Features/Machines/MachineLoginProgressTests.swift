import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct MachineLoginProgressTests {
    @Test func fastResultsWaitOnlyForTheRemainingReadTime() {
        for result in [MachineSetup.State.failed("Offline"), .done(.loggedIn)] {
            let clock = ManualClock()
            let progress = MachineLoginProgress(clock: clock)
            var shown: [MachineSetup.State] = []
            progress.receive(.running(.logIn)) { shown.append($0) }
            clock.advance(by: 0.2)
            progress.receive(result) { shown.append($0) }
            clock.advance(by: 0.4)
            #expect(shown == [.running(.logIn)])
            clock.advance(by: 0.1)
            #expect(shown == [.running(.logIn), result])
        }
    }

    @Test func cancellationSupersedesAPendingFailureAndSlowResultsDoNotWait() {
        let clock = ManualClock()
        let progress = MachineLoginProgress(clock: clock)
        var shown: [MachineSetup.State] = []
        func send(_ state: MachineSetup.State) { progress.receive(state) { shown.append($0) } }
        send(.running(.logIn))
        send(.failed("Offline"))
        send(.idle)
        send(.running(.logIn))
        clock.advance(by: 2)
        send(.done(.loggedIn))
        #expect(shown == [.running(.logIn), .idle, .running(.logIn), .done(.loggedIn)])
        #expect(!clock.hasPendingWork)
    }

    @Test func loginQuestionsNeverWaitForProgress() {
        let clock = ManualClock()
        let progress = MachineLoginProgress(clock: clock)
        let question = MachineLoginQuestion(prompt: .secret(headline: "Password"), isRetry: false)
        let asking = MachineSetup.State.asking(question, during: .logIn)
        var shown: [MachineSetup.State] = []
        progress.receive(.running(.logIn)) { shown.append($0) }
        progress.receive(asking) { shown.append($0) }
        #expect(shown == [.running(.logIn), asking])
    }
}
