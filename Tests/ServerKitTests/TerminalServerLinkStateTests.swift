import AppKit
import AppLog
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class TerminalServerLinkStateTests: XCTestCase {
    private var window: NSWindow!
    private var surface: GhosttySurface!
    private let recorder = LinkStateRecorder()
    // A server that cannot launch fails each connect the way a lost one does, without starting a process.
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
    private let clock = ManualClock()

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        surface = GhosttySurface()
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.delegate = recorder
        server.inputCutoff.timer = { [clock] in _ = clock.schedule(after: $0, $1) }
    }

    override func tearDown() async throws {
        server.close()
        surface.view.removeFromSuperview()
        surface.terminate()
        window.close()
        try await super.tearDown()
    }

    func test_aNewPaneThatCannotReachTheServer_runsDirectly_saysSo_andIsCountedWithItsReason() {
        XCTAssertEqual(server.directStartsReport, "- Panes run directly since launch: 0")

        server.start(surface, TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])

        waitUntil(!recorder.states.isEmpty, "the pane's link state", timeout: 10)
        XCTAssertEqual(recorder.states, [.direct])
        XCTAssertEqual(surface.linkState, .direct)
        XCTAssertTrue(surface.isStarted)
        let report = server.directStartsReport
        XCTAssertTrue(report.hasPrefix("- Panes run directly since launch: 1 (last: zen-server did not start:"), report)
    }

    func test_aPaneOnAnotherMachineThatCannotStart_staysOpenWithTheError() {
        server.start(surface, TerminalSurfaceConfig(command: "/bin/sh", machine: "air"), labels: [:])

        waitUntil(!server.serves(surface), "the failed run to let go of its pane", timeout: 10)
        XCTAssertTrue(
            surface.text(lastLines: 5)?.contains("No terminal started on air: zen-server did not start:") == true,
            surface.text(lastLines: 5) ?? "no text")
        XCTAssertFalse(recorder.exited, "a failed run closed its pane")
        XCTAssertTrue(surface.isStarted)
    }

    func test_theFocusedPaneOnAnotherMachineHoldsItsInput_untilItsLinkDrops() throws {
        server.reattach(surface, to: "air/t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])
        window.makeFirstResponder(surface.view)
        let focused = try XCTUnwrap(window.firstResponder as? NSView)

        let held = try XCTUnwrap(server.holdInput(ofPaneAt: focused))
        XCTAssertEqual(held.machine, "air")
        XCTAssertEqual(server.remoteAddress(ofPaneAt: focused), "air/t1")
        held.release()
        XCTAssertNil(server.holdInput(ofPaneAt: window.contentView))
        XCTAssertNil(server.remoteAddress(ofPaneAt: window.contentView))

        waitUntil(recorder.states.last == .reconnecting, "the pane to reconnect", timeout: 10)
        XCTAssertNil(server.holdInput(ofPaneAt: focused), "a reconnecting pane already holds its input")
        XCTAssertEqual(
            server.remoteAddress(ofPaneAt: focused), "air/t1", "a reconnecting pane is still on air, never this Mac")
    }

    func test_aPaneOnThisMacHoldsNothing() throws {
        server.reattach(surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])
        window.makeFirstResponder(surface.view)

        XCTAssertNil(server.holdInput(ofPaneAt: window.firstResponder))
        XCTAssertNil(server.remoteAddress(ofPaneAt: window.firstResponder))
    }

    func test_aRestoredPaneWhoseServerIsDown_reconnectsThenWaits_andNeverEnds() throws {
        server.attachRetryDelays = Array(repeating: 0.01, count: 5)
        server.reattach(surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])

        waitUntil(recorder.states.last == .reconnecting, "the pane to reconnect", timeout: 10)
        clock.advance(by: server.inputCutoff.delay)
        waitUntil(recorder.states.last == .waiting, "the pane to wait", timeout: 10)
        XCTAssertEqual(recorder.states, [.reconnecting, .waiting])
        XCTAssertEqual(surface.linkState, .waiting)
        let link = try XCTUnwrap(server.linkForTesting(of: surface))
        let pastTheRetries = server.attachRetryDelays.count + 2
        waitUntil(link.attemptsForTesting >= pastTheRetries, "attach attempts past the retry budget", timeout: 10)
        XCTAssertFalse(recorder.exited, "the pane ended on a lost link")
        XCTAssertTrue(server.serves(surface))
    }

    func test_aRestoredPaneClosedWhileItsLinkIsDown_settlesItsRelaunchOutcome() throws {
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-outage-\(UUID())")
        let previousSink = Log.fileSink
        Log.fileSink = LogFileSink(directory: logs, fileName: "zen-term.log", maxBytes: 1 << 20, maxFiles: 1)
        defer {
            Log.fileSink = previousSink
            try? FileManager.default.removeItem(at: logs)
        }
        server.reattach(
            surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [ServerLabel.pane: "7"])
        waitUntil(recorder.states.last == .reconnecting, "the pane to reconnect", timeout: 10)
        let link = try XCTUnwrap(server.linkForTesting(of: surface))

        server.terminated(link)

        let logged = { () -> String in
            Log.fileSink?.flush()
            return (try? String(contentsOf: logs.appendingPathComponent("zen-term.log"), encoding: .utf8)) ?? ""
        }
        let summaryAfterPane7 = { () -> Bool in
            let text = logged()
            guard let pane7 = text.range(of: "relaunch: pane 7 failed: its pane closed") else { return false }
            let summary = "relaunch: 0 reattached, 0 started fresh, 0 ran directly, 0 closed, 1 failed"
            return text[pane7.upperBound...].contains(summary)
        }
        waitUntil(summaryAfterPane7(), "the relaunch summary after pane 7", timeout: 10)
    }

    func test_aPaneWhoseTerminalEndsWhileItsLinkIsDown_dropsItsLinkNotice() throws {
        server.reattach(surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])
        waitUntil(recorder.states.last == .reconnecting, "the pane to reconnect", timeout: 10)
        let link = try XCTUnwrap(server.linkForTesting(of: surface))

        server.ended(link, TerminalEnding(reason: "not_found"))

        XCTAssertEqual(surface.linkState, .connected)
        XCTAssertEqual(recorder.states.last, .connected)
        XCTAssertTrue(recorder.exited)
    }
}
