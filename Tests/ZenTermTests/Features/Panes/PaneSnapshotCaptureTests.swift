import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneSnapshotCaptureTests {
    private nonisolated static func pane(_ token: Int) -> ListResult.Pane {
        ListResult.Pane(token: token, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
    }

    private nonisolated static func tab(_ id: String, _ title: String, active: Bool, panes: [Int]) -> ViewResult.Tab {
        ViewResult.Tab(key: UUID(), id: id, title: title, active: active, panes: panes.map(pane))
    }

    private nonisolated static func workspace(active: Bool, tabs: [ViewResult.Tab]) -> ViewResult.Workspace {
        ViewResult.Workspace(
            key: UUID(), title: "app", folder: "/work/app", machine: nil, configured: false, worktree: nil,
            active: active, tabs: tabs)
    }

    private static let window = ViewResult.Window(
        id: "w1", key: true,
        workspaces: [
            workspace(
                active: true,
                tabs: [
                    tab("w1.t1", "Shell", active: true, panes: [1, 2]),
                    tab("w1.t2", "Build", active: false, panes: [3, 4]),
                ]),
            workspace(active: false, tabs: [tab("w1.t3", "Docs", active: true, panes: [5])]),
        ])

    @Test func aPaneInTheShownTab_capturesTheWindow_terminalOrPage() throws {
        #expect(try PaneSnapshot.capture(of: 1, isPage: false, drawsPage: false, in: Self.window).get() == .window)
        #expect(try PaneSnapshot.capture(of: 2, isPage: true, drawsPage: false, in: Self.window).get() == .window)
    }

    @Test func aPageInAHiddenTab_capturesThePage_inThisWorkspaceOrAnother() throws {
        #expect(try PaneSnapshot.capture(of: 3, isPage: true, drawsPage: false, in: Self.window).get() == .page)
        #expect(try PaneSnapshot.capture(of: 5, isPage: true, drawsPage: false, in: Self.window).get() == .page)
    }

    @Test func inTheShownTab_aHiddenDrawersPageCapturesThePage_andItsTerminalIsLeftToTheWindow() throws {
        #expect(try PaneSnapshot.capture(of: 2, isPage: true, drawsPage: true, in: Self.window).get() == .page)
        #expect(try PaneSnapshot.capture(of: 1, isPage: false, drawsPage: true, in: Self.window).get() == .window)
    }

    @Test func aSizedPageInTheShownTab_capturesThePage_soItsPaneCannotClipIt() throws {
        #expect(try PaneSnapshot.capture(of: 1, isPage: true, drawsPage: true, in: Self.window).get() == .page)
    }

    @Test func aTerminalInAHiddenTab_isRefused_namingItsTab() {
        guard case .failure(let error) = PaneSnapshot.capture(of: 4, isPage: false, drawsPage: false, in: Self.window)
        else {
            Issue.record("A terminal in a hidden tab was captured.")
            return
        }
        #expect(error.code == .refused)
        #expect(error.message.contains("tab \"Build\" (w1.t2)"))
    }

    @Test func aPaneInNoTab_isNotShowing() {
        guard case .failure(let error) = PaneSnapshot.capture(of: 9, isPage: true, drawsPage: false, in: Self.window)
        else {
            Issue.record("A pane in no tab was captured.")
            return
        }
        #expect(error.code == .refused)
    }

    @Test func aWindowWhoseSizeSettles_isMeasuredAgainUntilItMatches() async throws {
        var measurements: [Int?] = [nil, nil, 7]
        var pauses = 0

        let measured = try await PaneSnapshot.settled(
            attempts: 3, pause: { pauses += 1 }, measure: { measurements.removeFirst() })

        #expect(measured == 7)
        #expect(pauses == 2)
    }

    @Test func aWindowThatKeepsChanging_failsAfterItsLastMeasurement() async throws {
        var measured = 0

        let error = await #expect(throws: ControlError.self) {
            try await PaneSnapshot.settled(
                attempts: 3, pause: {},
                measure: { () -> Int? in
                    measured += 1
                    return nil
                })
        }

        #expect(error?.code == .failed)
        #expect(error?.message == "The window moved while it was captured.")
        #expect(measured == 3)
    }

    @Test func aFailedWindowCapture_isTheLockedScreen_elseItsOwnError() {
        let moved = ControlError(.failed, "The window moved while it was captured.")
        #expect(PaneSnapshot.cause(of: moved, isScreenLocked: true) is PaneSnapshot.ScreenLocked)
        #expect((PaneSnapshot.cause(of: moved, isScreenLocked: false) as? ControlError)?.message == moved.message)
    }
}
