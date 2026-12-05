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
            awaitsRelaunchOutcome: false)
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
            awaitsRelaunchOutcome: false)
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

    func test_anEndedPane_bindsNothing() {
        let link = link()
        let attempt = link.beginAttempt()
        link.end()

        XCTAssertEqual(link.bind(attachment(80, 24), attachedAt: (80, 24), attempt: attempt), .ended)
    }
}
