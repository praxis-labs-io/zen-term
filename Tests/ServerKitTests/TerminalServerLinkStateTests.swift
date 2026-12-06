import AppKit
import AppLog
import XCTest

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class TerminalServerLinkStateTests: XCTestCase {
    private var window: NSWindow!
    private var surface: GhosttySurface!
    private let recorder = LinkStateRecorder()
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)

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
    }

    override func tearDown() async throws {
        server.close()
        surface.view.removeFromSuperview()
        surface.terminate()
        window.close()
        try await super.tearDown()
    }

    private func run(until condition: () -> Bool, within timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !condition() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    func test_aNewPaneThatCannotReachTheServer_runsDirectly_andSaysSo() {
        server.start(surface, TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])

        run(until: { !recorder.states.isEmpty }, within: 10)
        XCTAssertEqual(recorder.states, [.direct])
        XCTAssertEqual(surface.linkState, .direct)
        XCTAssertTrue(surface.isStarted)
    }

    func test_aPaneRunDirectly_isCountedForDiagnosticsWithItsReason() {
        XCTAssertEqual(server.directStartsReport, "- Panes run directly since launch: 0")

        server.start(surface, TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])

        run(until: { !recorder.states.isEmpty }, within: 10)
        let report = server.directStartsReport
        XCTAssertTrue(report.hasPrefix("- Panes run directly since launch: 1 (last: zen-server did not start:"), report)
    }

    // Longer than every attach retry delay summed, the budget a failure other than a lost link gets.
    func test_aRestoredPaneWhoseServerIsDown_reconnectsThenWaits_andNeverEnds() {
        server.inputCutoff = 0.3
        server.reattach(surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])

        run(until: { recorder.states.last == .waiting }, within: 10)
        XCTAssertEqual(recorder.states, [.reconnecting, .waiting])
        XCTAssertEqual(surface.linkState, .waiting)
        run(until: { recorder.exited }, within: 9)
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
            surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [TerminalServer.paneLabel: "7"])
        run(until: { recorder.states.last == .reconnecting }, within: 10)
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
        run(until: summaryAfterPane7, within: 10)
        XCTAssertTrue(summaryAfterPane7(), logged())
    }

    func test_aPaneWhoseTerminalEndsWhileItsLinkIsDown_dropsItsLinkNotice() throws {
        server.inputCutoff = 0.3
        server.reattach(surface, to: "t1", TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])
        run(until: { recorder.states.last == .reconnecting }, within: 10)
        let link = try XCTUnwrap(server.linkForTesting(of: surface))

        server.ended(link, TerminalEnding(reason: "not_found"))

        XCTAssertEqual(surface.linkState, .connected)
        XCTAssertEqual(recorder.states.last, .connected)
        XCTAssertTrue(recorder.exited)
    }
}
