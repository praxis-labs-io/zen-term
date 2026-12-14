import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// `zen pane read` reads the server's screen, so a resize changes how many rows it returns and never which.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerPaneReadTests: ServerSuite {
    private func numbered() async throws -> (ServerTerminal, ServerAttachment) {
        let terminal = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "seq 1 60; printf 'CURSOR'; exec sleep 100"], cwd: "/tmp",
                labels: ["owner": "zen-1169-tests"], columns: 80, rows: 24))
        let log = StreamLog()
        let attachment = try await connection.attach(terminal.address, columns: 80, rows: 24) { log.record($0) }
        await waitUntil("the cursor row", timeout: Self.serverTimeout) { log.text.contains("CURSOR") }
        return (terminal, attachment)
    }

    private func screen(after rows: Int, _ terminal: ServerTerminal, _ attachment: ServerAttachment) async throws
        -> [String]
    {
        attachment.resize(columns: 80, rows: rows)
        await waitUntil("the server to take \(rows) rows", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(terminal.address).rows) == rows
        }
        return try await connection.read(terminal.address, lines: 0).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @Test func aShrinkReadsTheBottomRowsItShows_cursorIncluded() async throws {
        let (terminal, attachment) = try await numbered()
        defer { attachment.detach() }

        let shown = try await screen(after: 10, terminal, attachment)

        #expect(shown == (52...60).map(String.init) + ["CURSOR"])
    }

    @Test func aGrowReadsOnlyTheRowsItShows() async throws {
        let (terminal, attachment) = try await numbered()
        defer { attachment.detach() }
        _ = try await screen(after: 17, terminal, attachment)

        let shown = try await screen(after: 27, terminal, attachment)

        #expect(shown.count == 27, "\(shown)")
        #expect(shown == (35...60).map(String.init) + ["CURSOR"])
    }
}
