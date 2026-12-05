import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class ServerTerminalLinkTests: XCTestCase {
    private let noServer = URL(fileURLWithPath: "/usr/bin/false")

    private func link() -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(
            surface: GhosttySurface(), server: TerminalServer(executable: noServer, session: nil), pane: "pane 1",
            awaitsRelaunchOutcome: false, inputCutoff: 120)
    }

    private func attachment(_ columns: Int, _ rows: Int) -> ServerAttachment {
        ServerAttachment(
            connection: ServerConnection(endpoint: ServerEndpoint(executable: noServer)), address: "t1",
            columns: columns, rows: rows, display: nil, onEvent: { _ in })
    }

    func test_anAttachMadeBeforeThePaneResized_isRefused_andTheNextAttemptAtTheNewSizeBinds() {
        let link = link()
        link.surfaceResized(columns: 73, rows: 24, cellWidth: 8, cellHeight: 16)
        let stale = link.beginAttempt()
        link.surfaceResized(columns: 90, rows: 30, cellWidth: 8, cellHeight: 16)

        XCTAssertEqual(link.bind(attachment(73, 24), attachedAt: (73, 24), attempt: stale), .resized)
        let fresh = link.beginAttempt()
        XCTAssertEqual(link.bind(attachment(90, 30), attachedAt: (90, 30), attempt: fresh), .bound)
    }

    func test_anAttachAtThePanesSize_bindsOnItsFirstAttempt() {
        let link = link()
        link.surfaceResized(columns: 73, rows: 24, cellWidth: 8, cellHeight: 16)

        XCTAssertEqual(link.bind(attachment(73, 24), attachedAt: (73, 24), attempt: link.beginAttempt()), .bound)
    }

    func test_outputHeldBeforeAnAttachBinds_reachesTheScreenWhenTheProgramEnds() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let surface = GhosttySurface()
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        let link = ServerTerminalLink(
            surface: surface, server: TerminalServer(executable: noServer, session: nil), pane: "pane 1",
            awaitsRelaunchOutcome: false, inputCutoff: 120)
        link.feed = surface.startExternal(TerminalSurfaceConfig(command: "/bin/sh"), host: link)
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        let grid = try XCTUnwrap(surface.grid)

        let attempt = link.beginAttempt()
        link.receive(.output(Data("zen-held\r\n".utf8)), from: attempt)
        link.receive(.ended(TerminalEnding(reason: "exited", exitCode: 0)), from: attempt)

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !screen(grid).contains("zen-held") {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(screen(grid).contains("zen-held"), "\(screen(grid))")
    }

    private func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private func cutoffLink(_ cutoff: TimeInterval = 0.2) -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(
            surface: GhosttySurface(), server: TerminalServer(executable: noServer, session: nil), pane: "pane 1",
            awaitsRelaunchOutcome: false, inputCutoff: cutoff)
    }

    private func waitFor(_ state: TerminalLinkState, on link: ServerTerminalLink, within timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, link.state != state { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(link.state, state)
    }

    func test_aDroppedLink_holdsInput_thenRefusesNewInputPastTheCutoff_andKeepsWhatItHeld() {
        let link = cutoffLink()
        link.linkDropped()
        XCTAssertEqual(link.state, .reconnecting)
        link.surfaceWrote(Data("held".utf8))

        waitFor(.waiting, on: link)
        link.surfaceWrote(Data("late".utf8))
        XCTAssertEqual(String(decoding: link.unsentForTesting, as: UTF8.self), "held")

        link.linkRestored()
        XCTAssertEqual(link.state, .connected)
        link.surfaceWrote(Data("-again".utf8))
        XCTAssertEqual(String(decoding: link.unsentForTesting, as: UTF8.self), "held-again")
    }

    func test_aLinkThatComesBack_startsItsCutoffAfreshOnTheNextDrop() {
        let link = cutoffLink(1)
        link.linkDropped()
        link.linkRestored()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        link.linkDropped()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(link.state, .reconnecting)
    }

    func test_theAttachmentDetachingAndReattaching_movesTheLinkState() {
        let link = cutoffLink()
        let attempt = link.beginAttempt()
        link.receive(.detached, from: attempt)
        XCTAssertEqual(link.state, .reconnecting)
        link.receive(.reattached, from: attempt)
        XCTAssertEqual(link.state, .connected)
    }

    func test_anAttachThatBindsWhileItsStreamIsUp_restoresTheLink() {
        let link = cutoffLink()
        link.linkDropped()
        let bound = attachment(80, 24)
        _ = bound.bind(1, program: nil, announce: false)

        XCTAssertEqual(link.bind(bound, attachedAt: (80, 24), attempt: link.beginAttempt()), .bound)
        XCTAssertEqual(link.state, .connected)
    }

    func test_anAttachWhoseStreamDroppedBeforeItBound_staysReconnecting() {
        let link = cutoffLink()
        let attempt = link.beginAttempt()
        let dropped = attachment(80, 24)
        _ = dropped.bind(1, program: nil, announce: false)
        dropped.unbind()
        link.receive(.detached, from: attempt)

        XCTAssertEqual(link.bind(dropped, attachedAt: (80, 24), attempt: attempt), .bound)
        XCTAssertEqual(link.state, .reconnecting)
    }

    func test_anEndedPane_bindsNothing() {
        let link = link()
        let attempt = link.beginAttempt()
        link.end()

        XCTAssertEqual(link.bind(attachment(80, 24), attachedAt: (80, 24), attempt: attempt), .ended)
    }
}
