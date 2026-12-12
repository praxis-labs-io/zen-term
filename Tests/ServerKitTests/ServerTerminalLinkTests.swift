import AppKit
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class ServerTerminalLinkTests: XCTestCase {
    private let noServer = URL(fileURLWithPath: "/usr/bin/false")
    private let clock = ManualClock()

    private func link() -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(
            surface: GhosttySurface(), server: TerminalServer(executable: noServer, session: nil), pane: "pane 1",
            token: nil, awaitsRelaunchOutcome: false, inputCutoff: InputCutoff())
    }

    private func attachment(_ columns: Int, _ rows: Int) -> ServerAttachment {
        ServerAttachment(
            connection: ServerConnection(endpoint: ServerEndpoint(executable: noServer)), address: "t1",
            columns: columns, rows: rows, display: nil, shown: true, onEvent: { _ in })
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

    private func drawnBy(_ machine: String, columns: Int, rows: Int) -> (ServerTerminalLink, Int) {
        let link = link()
        link.surfaceResized(columns: 80, rows: 24, cellWidth: 8, cellHeight: 16)
        let attempt = link.beginAttempt()
        XCTAssertEqual(link.bind(attachment(80, 24), attachedAt: (80, 24), attempt: attempt), .bound)
        link.receive(.sizedBy(.machine(machine)), from: attempt)
        link.receive(.sized(columns: columns, rows: rows), from: attempt)
        return (link, attempt)
    }

    func test_aSizeNotice_staysWhenThePanesRefitMatchesTheDrawnGrid_untilTheOwnerChanges() {
        let (link, attempt) = drawnBy("core-b", columns: 100, rows: 30)
        XCTAssertEqual(link.sizeOwner, .machine("core-b"))

        link.surfaceFits(columns: 100, rows: 30)
        XCTAssertEqual(link.sizeOwner, .machine("core-b"), "hiding the header it opened would refit the pane back")

        link.receive(.sizedBy(.thisViewer), from: attempt)
        XCTAssertNil(link.sizeOwner)
    }

    func test_aNewAttempt_forgetsWhoSetTheSize() {
        let (link, _) = drawnBy("core-b", columns: 100, rows: 30)

        _ = link.beginAttempt()

        XCTAssertNil(link.sizeOwner)
    }

    func test_aLateResizeForTheGridItDrew_isNeverReportedAsThePanesOwnSize() {
        let (link, attempt) = drawnBy("core-b", columns: 100, rows: 30)
        link.surfaceResized(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)
        link.receive(.sizedBy(.thisViewer), from: attempt)

        link.surfaceResized(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)
        XCTAssertEqual(link.size?.columns, 80)
        link.surfaceResized(columns: 82, rows: 25, cellWidth: 8, cellHeight: 16)
        XCTAssertEqual(link.size?.columns, 82)
    }

    func test_whenNobodySetsTheSize_thePaneKeepsTheGridItDrew_andNamesNoOwner() {
        let (link, attempt) = drawnBy("core-b", columns: 100, rows: 30)
        link.surfaceResized(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)

        link.receive(.sizedBy(.nobody), from: attempt)
        link.surfaceResized(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)

        XCTAssertNil(link.sizeOwner)
        XCTAssertEqual(link.size?.columns, 80, "a grid it still draws is never reported as its own")
        link.receive(.sized(columns: 120, rows: 40), from: attempt)
        XCTAssertTrue(link.awaitsSurfaceGridForTesting, "it still draws the server grid, so it waits")
    }

    func test_aResizeBackToTheGridLibghosttyHolds_releasesHeldOutput() {
        let (link, attempt) = drawnBy("core-b", columns: 100, rows: 30)
        link.surfaceResized(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)
        link.receive(.sized(columns: 120, rows: 40), from: attempt)
        XCTAssertTrue(link.awaitsSurfaceGridForTesting)

        link.receive(.sized(columns: 100, rows: 30), from: attempt)

        XCTAssertFalse(link.awaitsSurfaceGridForTesting, "libghostty already holds that grid, so no resize will come")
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
            token: nil, awaitsRelaunchOutcome: false, inputCutoff: InputCutoff())
        link.feed = surface.startExternal(TerminalSurfaceConfig(command: "/bin/sh"), host: link)
        defer {
            surface.view.removeFromSuperview()
            surface.terminate(by: .agent)
        }
        let grid = try XCTUnwrap(surface.grid)

        let attempt = link.beginAttempt()
        link.receive(.output(Data("zen-held\r\n".utf8), at: 1), from: attempt)
        link.receive(.ended(TerminalEnding(reason: "exited", exitCode: 0)), from: attempt)

        waitUntil(screen(grid).contains("zen-held"), "the held output on screen", timeout: 5)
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
            token: nil, awaitsRelaunchOutcome: false,
            inputCutoff: InputCutoff(delay: cutoff) { [clock] in _ = clock.schedule(after: $0, $1) })
    }

    func test_aDroppedLink_holdsInput_thenRefusesNewInputPastTheCutoff_andKeepsWhatItHeld() {
        let link = cutoffLink()
        link.linkDropped()
        XCTAssertEqual(link.state, .reconnecting)
        link.surfaceWrote(Data("held".utf8))

        clock.advance(by: 0.2)
        XCTAssertEqual(link.state, .waiting)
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
        clock.advance(by: 0.6)
        link.linkDropped()
        clock.advance(by: 0.6)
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
