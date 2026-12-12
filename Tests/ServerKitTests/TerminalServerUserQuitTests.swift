import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// An app a pane launched tells that pane's server a person quit it, straight over the socket the server named.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class TerminalServerUserQuitTests: ServerSuite {
    private func launcher() async throws -> (terminal: ServerTerminal, socket: String, attachment: ServerAttachment) {
        let terminal = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "printf 'SOCKET=%s;\\n' \"$HC_TERMINAL_SOCKET\"; read line; exit 0"],
                cwd: "/tmp", labels: ["owner": "zen-1247-tests"], columns: 200, rows: 24))
        let log = StreamLog()
        let attachment = try await connection.attach(terminal.address, columns: 200, rows: 24) { log.record($0) }
        await waitUntil("the socket", timeout: Self.serverTimeout) { log.text.contains(";") }
        let printed = try #require(log.text.split(separator: "SOCKET=").last?.split(separator: ";").first)
        return (terminal, String(printed), attachment)
    }

    @Test func aQuitToldOverTheSocket_isRecordedWhenTheProgramExits() async throws {
        let (terminal, socket, attachment) = try await launcher()

        #expect(throws: Never.self, "the socket \(socket) answers") {
            try ServerSocketCall.call("terminal.get", ["terminal": terminal.address], socket: socket, within: 15)
        }
        await TerminalServer.tellUserQuit(terminal.address, socket: socket, within: 15)
        attachment.write(Data("\n".utf8))

        var ended: ServerTerminal?
        await waitUntil("the program to exit", timeout: Self.serverTimeout) {
            let record = try await self.connection.terminal(terminal.address)
            ended = record.isLive ? nil : record
            return ended != nil
        }
        #expect(ended?.endedByUser == .quit)
    }

    @Test func aTerminalTheServerDoesNotKnow_isRefused() async throws {
        let (_, socket, _) = try await launcher()

        #expect(throws: ServerError.self) {
            try ServerSocketCall.call("terminal.user_quit", ["terminal": "t999999"], socket: socket, within: 15)
        }
    }

    @Test func noServerAtTheSocket_failsWithoutStartingOne() throws {
        let socket = root.url.appendingPathComponent("none.sock").path

        #expect(throws: ServerError.disconnected) {
            try ServerSocketCall.call("terminal.user_quit", ["terminal": "t1"], socket: socket, within: 15)
        }
        #expect(!FileManager.default.fileExists(atPath: socket), "the call started a server")
    }
}
