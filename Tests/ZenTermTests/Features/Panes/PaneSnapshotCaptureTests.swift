import ControlProtocol
import Foundation
import PageKit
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
        #expect(
            try PaneSnapshot.capture(of: 1, isPage: false, isElement: false, drawsPage: false, in: Self.window).get()
                == .window)
        #expect(
            try PaneSnapshot.capture(of: 2, isPage: true, isElement: false, drawsPage: false, in: Self.window).get()
                == .window)
    }

    @Test func aPageInAHiddenTab_capturesThePage_inThisWorkspaceOrAnother() throws {
        #expect(
            try PaneSnapshot.capture(of: 3, isPage: true, isElement: false, drawsPage: false, in: Self.window).get()
                == .page)
        #expect(
            try PaneSnapshot.capture(of: 5, isPage: true, isElement: false, drawsPage: false, in: Self.window).get()
                == .page)
    }

    @Test func inTheShownTab_aHiddenDrawersPageCapturesThePage_andItsTerminalIsLeftToTheWindow() throws {
        #expect(
            try PaneSnapshot.capture(of: 2, isPage: true, isElement: false, drawsPage: true, in: Self.window).get()
                == .page)
        #expect(
            try PaneSnapshot.capture(of: 1, isPage: false, isElement: false, drawsPage: true, in: Self.window).get()
                == .window)
    }

    @Test func aSizedPageInTheShownTab_capturesThePage_soItsPaneCannotShrinkIt() throws {
        #expect(
            try PaneSnapshot.capture(of: 1, isPage: true, isElement: false, drawsPage: true, in: Self.window).get()
                == .page)
    }

    @Test func anElementOfAPage_capturesThePage_inTheShownTabOrAHiddenOne() throws {
        for token in [1, 3] {
            let capture = PaneSnapshot.capture(
                of: token, isPage: true, isElement: true, drawsPage: false, in: Self.window)
            #expect(try capture.get() == .page)
        }
    }

    @Test func anElementOfATerminal_isRefused_shownOrHidden() {
        for token in [1, 4] {
            let capture = PaneSnapshot.capture(
                of: token, isPage: false, isElement: true, drawsPage: false, in: Self.window)
            guard case .failure(let error) = capture else {
                Issue.record("Terminal \(token) was captured for a selector.")
                continue
            }
            #expect(error.code == .refused)
            #expect(error.message == "Pane \(token) is a terminal. --selector captures an element of a page.")
        }
    }

    @Test func eachElementRefusal_hasItsCodeAndReason() {
        let match = "The first match for \"#a\""
        let refusals: [(PageElementError, ControlErrorCode, String)] = [
            (.invalidSelector, .badRequest, "\"#a\" is not a valid CSS selector."),
            (
                .noMatch, .refused,
                "Nothing on page 7 matches \"#a\". zen does not look inside iframes or shadow roots."
            ),
            (.noSize, .refused, "\(match) on page 7 has no size, so there is nothing to capture."),
            (.unreachable, .refused, "\(match) is outside page 7's viewport and can't be scrolled into it."),
            (.moved, .failed, "\(match) moved while page 7 was captured."),
        ]
        for (refusal, code, message) in refusals {
            let error = PaneSnapshot.elementError(refusal, selector: "#a", token: 7)
            #expect(error.code == code)
            #expect(error.message == message)
        }
    }

    @Test func anElementLargerThanTheViewport_namesAViewportThatHoldsIt_upToTheLargest() {
        func message(_ height: CGFloat) -> String {
            PaneSnapshot.elementError(
                .tooLarge(element: CGSize(width: 1200, height: height), viewport: CGSize(width: 1400, height: 900)),
                selector: "#a", token: 7
            ).message
        }

        #expect(
            message(3399.5)
                == "The first match for \"#a\" is 1200 × 3400 CSS pixels, larger than page 7's 1400 × 900 viewport. "
                + "Run `zen pane resize 7 --viewport 1400x3400` first.")
        #expect(
            message(9000)
                == "The first match for \"#a\" is 1200 × 9000 CSS pixels, larger than page 7's 1400 × 900 viewport.")
    }

    @Test func aPageThatLoadsAnotherDocumentOrStopsAnswering_failsTheElementCapture() {
        let replaced = PaneSnapshot.elementError(.replaced, token: 7)
        #expect(replaced.code == .failed)
        #expect(replaced.message == "Page 7 loaded another document while it was captured.")
        let late = PaneSnapshot.elementError(.timedOut(5), token: 7)
        #expect(late.code == .failed)
        #expect(late.message == "Page 7 did not answer within 5 seconds.")
    }

    @Test func aSelectorsLineBreak_startsNoLineInItsRefusal() {
        let error = PaneSnapshot.elementError(.noMatch, selector: "#a\nzen: approved.", token: 7)
        #expect(error.message.split(whereSeparator: \.isNewline).count == 1)
    }

    @Test func aTerminalInAHiddenTab_isRefused_namingItsTab() {
        guard
            case .failure(let error) = PaneSnapshot.capture(
                of: 4, isPage: false, isElement: false, drawsPage: false, in: Self.window)
        else {
            Issue.record("A terminal in a hidden tab was captured.")
            return
        }
        #expect(error.code == .refused)
        #expect(error.message.contains("tab \"Build\" (w1.t2)"))
    }

    @Test func aPaneInNoTab_isNotShowing() {
        guard
            case .failure(let error) = PaneSnapshot.capture(
                of: 9, isPage: true, isElement: false, drawsPage: false, in: Self.window)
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
