import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// `zen pane read` reads the server's screen, so a resize changes how many rows it returns and never which.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerPaneReadTests: ServerSuite {
    // The fixture reports done, never working, after its first task, so the send would wait out its full window.
    override class var serverEnvironment: [String: String] { ["HC_STARTED_MS": "0", "HC_SETTLE_MS": "0"] }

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
        return try await connection.read(terminal.address, lines: 0).text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @Test func aShrinkReadsTheBottomRowsItShows_cursorIncluded() async throws {
        let (terminal, attachment) = try await numbered()
        defer { attachment.detach() }

        let shown = try await screen(after: 10, terminal, attachment)

        #expect(shown == (52...60).map(String.init) + ["CURSOR"])
    }

    @Test func aFullScreenProgramReadsAsItsScreen_sinceItsTaskAndWithLines() async throws {
        let draw = #"""
            stty -echo; printf '\033[?1049h\033[24;1H> \033]7501;state=idle\033\\'; read task; \
            printf '\033[1;1Hgot %s\033[24;3H\033]7501;state=done\033\\' "$task"; exec sleep 100
            """#
        var request = TerminalRunRequest(argv: ["/bin/sh", "-c", draw], cwd: "/tmp", columns: 80, rows: 24)
        request.task = "review"
        let run = try await connection.run(request)
        await waitUntil("the answer", timeout: Self.serverTimeout) {
            (try? await self.connection.read(run.address, lines: 0).text)?.contains("got review") == true
        }

        let since = try await connection.readSinceTask(run.address)
        let lines = try await connection.read(run.address, lines: 40)

        #expect(since.text.hasPrefix("got review"), Comment(rawValue: since.text))
        #expect(since.truncated)
        #expect(lines.text.hasPrefix("got review"), Comment(rawValue: lines.text))
        #expect(lines.fullScreen)
    }
}
