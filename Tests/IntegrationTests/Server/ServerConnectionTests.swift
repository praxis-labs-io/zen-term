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
            take) stty raw -echo; echo TAKING; N=$(head -c 2097152 | wc -c | tr -d ' '); stty sane; echo "TOOK:$N" ;;
            quit) exit 3 ;;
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

    private func focusedReporter() async throws -> (ServerAttachment, StreamLog) {
        let terminal = try await connection.run(
            TerminalRunRequest(
                argv: [
                    "/bin/sh", "-c",
                    "stty raw -echo; printf '\\033[?1004hREADY\\r\\n'; "
                        + "n=0; while :; do n=$((n+1)); "
                        + "printf 'GOT%d %s\\r\\n' $n \"$(head -c 3 | od -An -tx1 | tr -d ' \\n')\"; done",
                ],
                cwd: "/tmp", labels: ["owner": "zen-779-tests"], columns: 80, rows: 24))
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY") }
        attachment.focus(true)
        await waitUntil("focus in", timeout: Self.serverTimeout) { log.text.contains("GOT1 1b5b49") }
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
    }

    @Test func outputPastTheFirstCreditWindowKeepsFlowing() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("flood\n".utf8))
        await waitUntil("output past 256 KiB to arrive", timeout: Self.serverTimeout) { log.text.contains("FLOODED") }
    }

    @Test func theProgramExitingEndsTheStreamWithItsCode() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("quit\n".utf8))
        await waitUntil("the stream to end", timeout: Self.serverTimeout) { log.ending != nil }
        #expect(log.ending == TerminalEnding(reason: "exited", exitCode: 3))
        #expect(!log.events.contains(.detached), "an exit read as a lost link")
        let record = try await connection.terminal(terminal.address)
        #expect(!record.isLive)
    }

    @Test func closingATerminalEndsItsProgramAndItsStream() async throws {
        let terminal = try await runProgram()
        let (_, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        let closed = try await connection.kill(terminal.address, caller: nil, byUser: false)
        #expect(!closed.isLive)
        #expect(closed.reason == "killed")
        await waitUntil("the stream to end", timeout: Self.serverTimeout) { log.ending != nil }
        #expect(log.ending?.reason == "killed")
        #expect(closed.endedByUser == nil, "a kill no person asked for reads as the user's close")
    }

    @Test func aKillByThePersonRecordsTheirClose() async throws {
        let terminal = try await runProgram()

        let closed = try await connection.kill(terminal.address, caller: nil, byUser: true)

        #expect(closed.reason == "killed")
        #expect(closed.endedByUser == .close)
        #expect(try await connection.terminal(terminal.address).endedByUser == .close)
    }

    @Test func anExitAfterThePersonQuitRecordsTheirQuit() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        let quitting = try await connection.userQuit(terminal.address)
        #expect(quitting.isLive)
        #expect(quitting.endedByUser == nil, "a quit recorded before the program ended")
        attachment.write(Data("quit\n".utf8))
        await waitUntil("the stream to end", timeout: Self.serverTimeout) { log.ending != nil }

        let ended = try await connection.terminal(terminal.address)
        #expect(ended.exitCode == 3)
        #expect(ended.endedByUser == .quit)
        let refusal = await #expect(throws: ServerError.self, "a quit of a finished program") {
            try await self.connection.userQuit(terminal.address)
        }
        guard case .refused(let kind, _, _) = refusal else {
            Issue.record("not a refusal: \(String(describing: refusal))")
            return
        }
        #expect(kind == "finished")
    }

    @Test func theEventSnapshotListsEachTerminalWithItsLabels_andTheConnectionAnswersOn() async throws {
        let terminal = try await runProgram()

        let watched = try await connection.watchedTerminals()

        #expect(watched.first { $0.address == terminal.address }?.labels["owner"] == "zen-899-tests")
        #expect(try await connection.terminals().contains { $0.address == terminal.address })
    }

    @Test func aDetachedTerminalKeepsRunningAndRepaintsForTheNextViewer() async throws {
        let terminal = try await runProgram()
        let (first, firstLog) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { firstLog.text.contains("READY ") }
        first.write(Data("before\n".utf8))
        await waitUntil("GOT:before", timeout: Self.serverTimeout) { firstLog.text.contains("GOT:before") }

        first.detach()
        let (second, secondLog) = try await attach(terminal)
        await waitUntil("the first paint to show the earlier screen", timeout: Self.serverTimeout) {
            secondLog.text.contains("GOT:before")
        }
        second.write(Data("after\n".utf8))
        await waitUntil("GOT:after", timeout: Self.serverTimeout) { secondLog.text.contains("GOT:after") }
        #expect(!firstLog.text.contains("GOT:after"), "a detached stream receives nothing more")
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

    @Test func aFocusChangeWhileTheStreamIsDownReachesTheProgramOnceItReattaches() async throws {
        let (attachment, log) = try await focusedReporter()

        attachment.unbind()
        attachment.focus(false)
        let status = try await root.hc(["server", "restart"])
        #expect(status == 0)

        await waitUntil("focus out once the stream reattaches", timeout: .seconds(30)) {
            log.text.contains("GOT2 1b5b4f")
        }
    }

    @Test func anUnchangedFocusIsSentAgainOnceTheStreamReattaches() async throws {
        let (attachment, log) = try await focusedReporter()

        attachment.unbind()
        let status = try await root.hc(["server", "restart"])
        #expect(status == 0)

        await waitUntil("focus in again once the stream reattaches", timeout: .seconds(30)) {
            log.text.contains("GOT2 1b5b49")
        }
    }

    @Test func aKeptTerminalKeepsItsAttachmentThroughALossAndReattachesToItsNewShell() async throws {
        let terminal = try await runProgram()
        let status = try await root.hc(["keep", terminal.address])
        #expect(status == 0)
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        kill(pid_t(try #require(terminal.pid)), SIGKILL)
        await waitUntil("the server to close the lost program's stream", timeout: Self.serverTimeout) {
            attachment.channel == nil
        }
        attachment.write(Data("echo LEAKED-$((1+1))\n".utf8))
        await waitUntil("the attachment to reattach to the new shell", timeout: .seconds(30)) { log.reattaches > 0 }
        #expect(log.ending == nil, "\(log.events.suffix(3))")

        attachment.write(Data("echo AFTER-$((20+22))\n".utf8))
        await waitUntil("the new shell to answer", timeout: Self.serverTimeout) { log.text.contains("AFTER-42") }
        #expect(log.ending == nil)
        #expect(!log.text.contains("LEAKED-2"), "input for the lost program ran in its replacement")
        let record = try await connection.terminal(terminal.address)
        #expect(record.isLive)
        #expect(record.pid != terminal.pid)
    }

    @Test func aWriteOverTheHeldLimitArrivesWholeWhileConnected() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("take\n".utf8))
        await waitUntil("the program to read raw input", timeout: Self.serverTimeout) { log.text.contains("TAKING") }
        attachment.write(Data(repeating: UInt8(ascii: "x"), count: 2 << 20))
        await waitUntil("all 2 MiB to arrive", timeout: .seconds(30)) { log.text.contains("TOOK:") }
        #expect(log.text.contains("TOOK:2097152"), Comment(rawValue: String(log.text.suffix(80))))
    }

    @Test func aWriteRightBeforeDetachStillReachesTheProgram() async throws {
        let terminal = try await runProgram()
        let (first, firstLog) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { firstLog.text.contains("READY ") }

        first.write(Data("parting\n".utf8))
        first.detach()
        let (_, secondLog) = try await attach(terminal)
        await waitUntil("the write before detach to reach the program", timeout: Self.serverTimeout) {
            secondLog.text.contains("GOT:parting")
        }
    }
}
