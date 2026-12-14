import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerConnectionTests: ServerSuite {
    nonisolated private static let program = """
        printf 'READY %s\\n' $$
        while read line; do
          case $line in
            size) echo "SIZE:$(stty size)" ;;
            color) stty raw -echo min 0 time 10; printf '\\033]11;?\\033\\\\'
              R=$(head -c 40 | tr -dc 'a-z0-9:/'); stty sane; echo "COLOR:$R" ;;
            flood) head -c 1000000 /dev/zero | tr '\\0' x; echo; echo FLOODED ;;
            *) echo "GOT:$line" ;;
          esac
        done
        """

    private func runProgram() async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", Self.program], cwd: "/tmp", labels: ["owner": "zen-899-tests"],
                columns: 80, rows: 24))
    }

    private func attach(_ terminal: ServerTerminal, columns: Int = 80, rows: Int = 24) async throws
        -> (ServerAttachment, StreamLog)
    {
        let log = StreamLog()
        let attachment = try await connection.attach(terminal.address, columns: columns, rows: rows) {
            log.record($0)
        }
        return (attachment, log)
    }

    @Test func aTerminalRunsAttachesExchangesBytesResizesAndReadsFacts() async throws {
        let terminal = try await runProgram()
        #expect(terminal.isLive)
        #expect(terminal.labels["owner"] == "zen-899-tests")
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("hello\n".utf8))
        await waitUntil("GOT:hello", timeout: Self.serverTimeout) { log.text.contains("GOT:hello") }

        attachment.resize(columns: 100, rows: 30)
        attachment.write(Data("size\n".utf8))
        await waitUntil("SIZE:30 100", timeout: Self.serverTimeout) { log.text.contains("SIZE:30 100") }
        let resized = try await connection.terminal(terminal.address)
        #expect(resized.columns == 100)
        #expect(resized.rows == 30)

        attachment.report(ViewerDisplay(background: "#123456", foreground: "#abcdef"))
        attachment.write(Data("color\n".utf8))
        await waitUntil("the program's background query answered from the reported facts", timeout: .seconds(5)) {
            log.text.contains("rgb:1212/3434/5656")
        }

        let listed = try await connection.terminals(labels: ["owner": "zen-899-tests"])
        #expect(listed.map(\.address) == [terminal.address])

        attachment.write(Data("flood\n".utf8))
        await waitUntil("output past 256 KiB to arrive", timeout: Self.serverTimeout) { log.text.contains("FLOODED") }
    }

    @Test func theLayoutDocumentWritesOnlyAtItsCurrentVersion() async throws {
        let blank = try await connection.document(named: "zenterm-layout")
        #expect(blank == ServerDocument(json: nil, version: 0))

        let layout = Data(#"{"tabs":[{"panes":["t1"]}]}"#.utf8)
        let version = try await connection.setDocument(named: "zenterm-layout", json: layout, version: 0)
        #expect(version == 1)
        let read = try await connection.document(named: "zenterm-layout")
        #expect(read.version == 1)
        let json = try #require(read.json)
        #expect(
            try JSONSerialization.jsonObject(with: json) as? NSDictionary == JSONSerialization.jsonObject(with: layout)
                as? NSDictionary)

        do {
            _ = try await connection.setDocument(named: "zenterm-layout", json: layout, version: 0)
            Issue.record("a stale version wrote")
        } catch ServerError.refused(let kind, _, _) {
            #expect(kind == "conflict")
        }
    }

    @Test func aServerRestartReattachesAndTheProgramKeepsRunning() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }
        attachment.write(Data("before\n".utf8))
        await waitUntil("GOT:before", timeout: Self.serverTimeout) { log.text.contains("GOT:before") }

        let status = try await root.hc(["server", "restart"])
        #expect(status == 0)
        await waitUntil("the attachment to reattach", timeout: .seconds(30)) { log.reattaches > 0 }
        #expect(log.ending == nil, "\(log.events.suffix(3))")
        let detached = log.events.firstIndex(of: .detached)
        let reattached = log.events.firstIndex(of: .reattached)
        #expect(detached != nil, "the drop was never reported")
        #expect((detached ?? .max) < (reattached ?? .min), "the drop was reported after the reattach")

        attachment.write(Data("after\n".utf8))
        await waitUntil("the same program to answer after the restart", timeout: Self.serverTimeout) {
            log.text.contains("GOT:after")
        }
        let record = try await connection.terminal(terminal.address)
        #expect(record.pid == terminal.pid)
        #expect(record.isLive)
    }

    @Test func bytesWrittenWhileTheStreamIsDownArriveInOrderOnceItReattaches() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.unbind()
        for word in ["one", "two", "three"] { attachment.write(Data("\(word)\n".utf8)) }
        let status = try await root.hc(["server", "restart"])
        #expect(status == 0)
        await waitUntil("the held lines to reach the program", timeout: .seconds(30)) { log.text.contains("GOT:three") }

        let text = log.text
        let answers = ["GOT:one", "GOT:two", "GOT:three"].compactMap { text.range(of: $0)?.lowerBound }
        #expect(answers.count == 3, Comment(rawValue: text))
        #expect(answers == answers.sorted(), "the held lines arrived out of order: \(text)")
    }
}
