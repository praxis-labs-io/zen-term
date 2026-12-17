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
        #expect(try PaneSnapshot.capture(of: 1, isPage: false, isDetached: false, in: Self.window).get() == .window)
        #expect(try PaneSnapshot.capture(of: 2, isPage: true, isDetached: false, in: Self.window).get() == .window)
    }

    @Test func aPageInAHiddenTab_capturesThePage_inThisWorkspaceOrAnother() throws {
        #expect(try PaneSnapshot.capture(of: 3, isPage: true, isDetached: false, in: Self.window).get() == .page)
        #expect(try PaneSnapshot.capture(of: 5, isPage: true, isDetached: false, in: Self.window).get() == .page)
    }

    @Test func inTheShownTab_aHiddenDrawersPageCapturesThePage_andItsTerminalIsLeftToTheWindow() throws {
        #expect(try PaneSnapshot.capture(of: 2, isPage: true, isDetached: true, in: Self.window).get() == .page)
        #expect(try PaneSnapshot.capture(of: 1, isPage: false, isDetached: true, in: Self.window).get() == .window)
    }

    @Test func aTerminalInAHiddenTab_isRefused_namingItsTab() {
        guard case .failure(let error) = PaneSnapshot.capture(of: 4, isPage: false, isDetached: false, in: Self.window)
        else {
            Issue.record("A terminal in a hidden tab was captured.")
            return
        }
        #expect(error.code == .refused)
        #expect(error.message.contains("tab \"Build\" (w1.t2)"))
    }

    @Test func aPaneInNoTab_isNotShowing() {
        guard case .failure(let error) = PaneSnapshot.capture(of: 9, isPage: true, isDetached: false, in: Self.window)
        else {
            Issue.record("A pane in no tab was captured.")
            return
        }
        #expect(error.code == .refused)
    }

    @Test func aSizeThatDiffers_isTheLockedScreen_orAWindowThatMoved() throws {
        let window = CGSize(width: 900, height: 560)
        let captured = CGSize(width: 810, height: 504)
        #expect(throws: PaneSnapshot.ScreenLocked.self) {
            try PaneSnapshot.checkSize(captured, of: window, isScreenLocked: true)
        }
        #expect(throws: ControlError.self) {
            try PaneSnapshot.checkSize(captured, of: window, isScreenLocked: false)
        }
        try PaneSnapshot.checkSize(window, of: window, isScreenLocked: true)
    }
}
