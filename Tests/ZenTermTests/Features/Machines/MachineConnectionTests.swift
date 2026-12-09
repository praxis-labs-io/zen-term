import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineConnectionTests {
    private func shown(
        _ state: TerminalKit.Machine.State, build: String? = nil, bundled: String? = nil,
        _ activity: MachineConnection.Activity = .resting
    ) -> MachineConnection {
        MachineConnection.of(
            TerminalKit.Machine(id: "c1", name: "air", state: state, target: "drew@air.local", build: build),
            bundledBuild: bundled, activity: activity)
    }

    @Test func eachState_offersTheOneActionItNeeds_andSaysWhyAtRest() {
        #expect(shown(.connected, build: "a").action == .reconnect)
        #expect(
            shown(.connected, build: "a").line == "Its workspaces are in the sidebar.", "this Mac's build is unread")
        #expect(shown(.connected, build: "a", bundled: "a").line == "Its server matches this Mac's.")
        #expect(shown(.connected, build: "a", bundled: "b").action == .update)
        #expect(
            shown(.connected, build: "a", bundled: "b").line
                == "Its server differs from this Mac's. Updating keeps its programs running.")
        #expect(shown(.needsLogin).action == .logIn)
        #expect(shown(.needsLogin).line == "Log in to reach its workspaces.")
        #expect(shown(.needsUpdate).action == .update)
        #expect(shown(.unreachable).action == .reconnect)
        #expect(shown(.unreachable).line == "ZenTerm can't reach it.")
        #expect(shown(.unreachable).word == "Not Connected")
        #expect(shown(.unreachable).address == "drew@air.local")
    }

    @Test func aMachineDialingOnItsOwn_waits_withTheLineWorking() {
        let dialing = shown(.connecting)
        #expect(!dialing.actionEnabled)
        #expect(dialing.isWorking)
        #expect(dialing.line == "Reaching air…")
        #expect(!dialing.holdsForm, "Remove and Save stay live while it dials")
    }

    @Test func work_disablesTheAction_aResultStays_andAFailureIsAnError() {
        let working = shown(.needsLogin, .working("Logging in to air…", holdsForm: true))
        #expect(!working.actionEnabled && working.isWorking && working.holdsForm)
        #expect(working.line == "Logging in to air…")

        let done = shown(.connected, .succeeded("Logged in."))
        #expect(done.line == "Logged in." && !done.lineIsError && done.actionEnabled)

        let failed = shown(.needsLogin, .failed("Couldn't log in to air: no route"))
        #expect(failed.lineIsError && !failed.isWorking)
    }

    @Test func aServerThatReportsNoBuild_isAnOlderRelease_andIsNotOfferedAnUpdate() {
        let old = shown(.connected, build: nil, bundled: "b")
        #expect(old.line == "Its server is an older ZenTerm release.")
        #expect(old.action == .reconnect, "that server belongs to the ZenTerm.app there")
        #expect(shown(.connected, build: nil, bundled: nil).line == "Its server is an older ZenTerm release.")
    }
}
