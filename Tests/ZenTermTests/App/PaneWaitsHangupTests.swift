import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneWaitsHangupTests {
    private let clock = ManualClock()
    private let waits = PaneWaits()

    init() { waits.clock = clock }

    private func watched(_ token: Int) -> PaneWait.Watched {
        let pane = ListResult.Pane(token: token, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        return PaneWait.Watched(
            token: token, surfaceID: SurfaceID(raw: token), surface: nil,
            closesOnExit: false, pane: { pane }, exit: { nil })
    }

    private func gone() -> ControlHangup {
        let hangup = ControlHangup()
        hangup.hangUp()
        return hangup
    }

    @Test func aWaitWhoseCallerAlreadyHungUp_leavesNoTimerRunning() throws {
        let wait = try #require(PaneWait(watched(1), output: nil) { _ in })

        waits.hold(wait, timeout: 30, hangup: gone())

        #expect(!clock.hasPendingWork)
    }
}
