import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WindowlessAsksTests {
    private final class Sent {
        var posted: [WindowlessAsks.Banner] = []
        var cleared: [String] = []
    }

    private func asks(_ sent: Sent) -> WindowlessAsks {
        WindowlessAsks(post: { sent.posted.append($0) }, clear: { sent.cleared.append($0) })
    }

    private func agents(_ states: [String: TerminalProgramStatus]) -> ServerAgents {
        let agents = ServerAgents()
        agents.update(states.mapValues { TerminalStatusRecord(status: $0, turn: 0) })
        return agents
    }

    private let asking = TerminalProgramStatus(state: .blocked(.permission), app: "claude-code", message: "Allow edit?")

    @Test func anAgentThatStartsWaitingWithNoWindowOpenIsBanneredOnce_andClearedWhenItStopsWaiting() {
        let sent = Sent()
        let asks = asks(sent)

        asks.agentsChanged(agents(["t1": asking]), windowless: true, pushes: true)
        asks.agentsChanged(agents(["t1": asking]), windowless: true, pushes: true)
        asks.agentsChanged(agents(["t1": TerminalProgramStatus(state: .working)]), windowless: true, pushes: true)

        #expect(sent.posted == [WindowlessAsks.Banner(address: "t1", title: "claude", body: "Allow edit?")])
        #expect(sent.cleared == ["t1"])
    }

    @Test func aWaitThatBeganWithAWindowOpenIsNotBanneredWhenTheWindowCloses() {
        let sent = Sent()
        let asks = asks(sent)

        asks.agentsChanged(agents(["t1": asking]), windowless: false, pushes: true)
        asks.agentsChanged(
            agents(["t1": asking, "t2": TerminalProgramStatus(state: .failed)]), windowless: true, pushes: true)

        #expect(sent.posted.map(\.address) == ["t2"])
        #expect(sent.posted.first?.body == "Stopped with an error.")
    }

    @Test func noBannerPostsWhileNotificationsAreOffOrTheAppIsActive() {
        let sent = Sent()
        let asks = asks(sent)

        asks.agentsChanged(agents(["t1": asking]), windowless: true, pushes: false)

        #expect(sent.posted.isEmpty)
    }

    @Test func aBannerNamesTheAgentsTaskThenItsName_andSaysWhatItWaitsFor() {
        let titled = TerminalProgramStatus(state: .blocked(.question), app: "pi", title: "Fix the build")
        #expect(
            WindowlessAsks.banner("t1", titled)
                == .init(address: "t1", title: "Fix the build", body: "Waiting for your answer."))
        let bare = TerminalProgramStatus(state: .blocked(nil))
        #expect(
            WindowlessAsks.banner("t2", bare)
                == .init(address: "t2", title: "agent", body: "Waiting for your approval."))
    }

    @Test func aClickLandsOnceAWindowShowsTheAgentsPane_clearingItsBanner_andDroppingItDropsTheClick() {
        let sent = Sent()
        let asks = asks(sent)
        let clicked = Date()
        var shown: [String] = []

        asks.focus("t1", at: clicked)
        asks.land(at: clicked) { _ in false }
        #expect(asks.pendingFocus == "t1")
        asks.land(at: clicked) {
            shown.append($0)
            return true
        }
        asks.land(at: clicked) {
            shown.append($0)
            return true
        }
        #expect(shown == ["t1"])
        #expect(sent.cleared == ["t1"])

        asks.focus("t2", at: clicked)
        asks.dropFocus()
        #expect(asks.pendingFocus == nil)
    }

    @Test func aClickThatHasNotLandedBeforeItExpiresNeverLands() {
        let asks = asks(Sent())
        let clicked = Date()
        var shown: [String] = []

        asks.focus("t1", at: clicked)
        asks.land(at: clicked.addingTimeInterval(WindowlessAsks.focusExpiry)) {
            shown.append($0)
            return true
        }

        #expect(shown.isEmpty)
        #expect(asks.pendingFocus == nil)
    }
}
