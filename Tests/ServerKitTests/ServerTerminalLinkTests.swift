import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class ServerTerminalLinkTests: XCTestCase {
    private let noServer = URL(fileURLWithPath: "/usr/bin/false")

    private func link() -> ServerTerminalLink {
        _ = NSApplication.shared
        return ServerTerminalLink(surface: GhosttySurface(), server: TerminalServer(executable: noServer, session: nil))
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

    func test_anEndedPane_bindsNothing() {
        let link = link()
        let attempt = link.beginAttempt()
        link.end()

        XCTAssertEqual(link.bind(attachment(80, 24), attachedAt: (80, 24), attempt: attempt), .ended)
    }
}
