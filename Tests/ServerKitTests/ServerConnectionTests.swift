import XCTest
import ZenTermTestSupport

@testable import ServerKit

final class ServerConnectionTests: ServerTestCase {
    private static let program = """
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

    func test_aTerminalRunsAttachesExchangesBytesResizesAndReadsFacts() async throws {
        let terminal = try await runProgram()
        XCTAssertTrue(terminal.isLive)
        XCTAssertEqual(terminal.labels["owner"], "zen-899-tests")
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("hello\n".utf8))
        await waitUntil("GOT:hello", timeout: Self.serverTimeout) { log.text.contains("GOT:hello") }

        attachment.resize(columns: 100, rows: 30)
        attachment.write(Data("size\n".utf8))
        await waitUntil("SIZE:30 100", timeout: Self.serverTimeout) { log.text.contains("SIZE:30 100") }
        let resized = try await connection.terminal(terminal.address)
        XCTAssertEqual(resized.columns, 100)
        XCTAssertEqual(resized.rows, 30)

        attachment.report(ViewerDisplay(background: "#123456", foreground: "#abcdef"))
        attachment.write(Data("color\n".utf8))
        await waitUntil("the program's background query answered from the reported facts", timeout: .seconds(5)) {
            log.text.contains("rgb:1212/3434/5656")
        }

        let listed = try await connection.terminals(labels: ["owner": "zen-899-tests"])
        XCTAssertEqual(listed.map(\.address), [terminal.address])
    }

    func test_outputPastTheFirstCreditWindowKeepsFlowing() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("flood\n".utf8))
        await waitUntil("output past 256 KiB to arrive", timeout: Self.serverTimeout) { log.text.contains("FLOODED") }
    }

    func test_theProgramExitingEndsTheStreamWithItsCode() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("quit\n".utf8))
        await waitUntil("the stream to end", timeout: Self.serverTimeout) { log.ending != nil }
        XCTAssertEqual(log.ending, TerminalEnding(reason: "exited", exitCode: 3))
        XCTAssertFalse(log.events.contains(.detached), "an exit read as a lost link")
        let record = try await connection.terminal(terminal.address)
        XCTAssertFalse(record.isLive)
    }

    func test_closingATerminalEndsItsProgramAndItsStream() async throws {
        let terminal = try await runProgram()
        let (_, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        let closed = try await connection.kill(terminal.address)
        XCTAssertFalse(closed.isLive)
        XCTAssertEqual(closed.reason, "killed")
        await waitUntil("the stream to end", timeout: Self.serverTimeout) { log.ending != nil }
        XCTAssertEqual(log.ending?.reason, "killed")
    }

    func test_aDetachedTerminalKeepsRunningAndRepaintsForTheNextViewer() async throws {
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
        XCTAssertFalse(firstLog.text.contains("GOT:after"), "a detached stream receives nothing more")
    }

    func test_theLayoutDocumentWritesOnlyAtItsCurrentVersion() async throws {
        let blank = try await connection.document(named: "zenterm-layout")
        XCTAssertEqual(blank, ServerDocument(json: nil, version: 0))

        let layout = Data(#"{"tabs":[{"panes":["t1"]}]}"#.utf8)
        let version = try await connection.setDocument(named: "zenterm-layout", json: layout, version: 0)
        XCTAssertEqual(version, 1)
        let read = try await connection.document(named: "zenterm-layout")
        XCTAssertEqual(read.version, 1)
        let json = try XCTUnwrap(read.json)
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: json) as? NSDictionary,
            try JSONSerialization.jsonObject(with: layout) as? NSDictionary)

        do {
            _ = try await connection.setDocument(named: "zenterm-layout", json: layout, version: 0)
            XCTFail("a stale version wrote")
        } catch ServerError.refused(let kind, _, _) {
            XCTAssertEqual(kind, "conflict")
        }
    }

    func test_aServerRestartReattachesAndTheProgramKeepsRunning() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }
        attachment.write(Data("before\n".utf8))
        await waitUntil("GOT:before", timeout: Self.serverTimeout) { log.text.contains("GOT:before") }

        let status = try await root.hc(["server", "restart"])
        XCTAssertEqual(status, 0)
        await waitUntil("the attachment to reattach", timeout: .seconds(30)) { log.reattaches > 0 }
        XCTAssertNil(log.ending, "\(log.events.suffix(3))")
        let detached = log.events.firstIndex(of: .detached)
        let reattached = log.events.firstIndex(of: .reattached)
        XCTAssertNotNil(detached, "the drop was never reported")
        XCTAssertLessThan(detached ?? .max, reattached ?? .min, "the drop was reported after the reattach")

        attachment.write(Data("after\n".utf8))
        await waitUntil("the same program to answer after the restart", timeout: Self.serverTimeout) {
            log.text.contains("GOT:after")
        }
        let record = try await connection.terminal(terminal.address)
        XCTAssertEqual(record.pid, terminal.pid)
        XCTAssertTrue(record.isLive)
    }

    func test_bytesWrittenWhileTheStreamIsDownArriveInOrderOnceItReattaches() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.unbind()
        for word in ["one", "two", "three"] { attachment.write(Data("\(word)\n".utf8)) }
        let status = try await root.hc(["server", "restart"])
        XCTAssertEqual(status, 0)
        await waitUntil("the held lines to reach the program", timeout: .seconds(30)) { log.text.contains("GOT:three") }

        let text = log.text
        let answers = ["GOT:one", "GOT:two", "GOT:three"].compactMap { text.range(of: $0)?.lowerBound }
        XCTAssertEqual(answers.count, 3, text)
        XCTAssertEqual(answers, answers.sorted(), "the held lines arrived out of order: \(text)")
    }

    func test_aFocusChangeWhileTheStreamIsDownReachesTheProgramOnceItReattaches() async throws {
        let (attachment, log) = try await focusedReporter()

        attachment.unbind()
        attachment.focus(false)
        let status = try await root.hc(["server", "restart"])
        XCTAssertEqual(status, 0)

        await waitUntil("focus out once the stream reattaches", timeout: .seconds(30)) {
            log.text.contains("GOT2 1b5b4f")
        }
    }

    func test_anUnchangedFocusIsSentAgainOnceTheStreamReattaches() async throws {
        let (attachment, log) = try await focusedReporter()

        attachment.unbind()
        let status = try await root.hc(["server", "restart"])
        XCTAssertEqual(status, 0)

        await waitUntil("focus in again once the stream reattaches", timeout: .seconds(30)) {
            log.text.contains("GOT2 1b5b49")
        }
    }

    func test_aKeptTerminalKeepsItsAttachmentThroughALossAndReattachesToItsNewShell() async throws {
        let terminal = try await runProgram()
        let status = try await root.hc(["keep", terminal.address])
        XCTAssertEqual(status, 0)
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        kill(pid_t(try XCTUnwrap(terminal.pid)), SIGKILL)
        await waitUntil("the server to close the lost program's stream", timeout: Self.serverTimeout) {
            attachment.channel == nil
        }
        attachment.write(Data("echo LEAKED-$((1+1))\n".utf8))
        await waitUntil("the attachment to reattach to the new shell", timeout: .seconds(30)) { log.reattaches > 0 }
        XCTAssertNil(log.ending, "\(log.events.suffix(3))")

        attachment.write(Data("echo AFTER-$((20+22))\n".utf8))
        await waitUntil("the new shell to answer", timeout: Self.serverTimeout) { log.text.contains("AFTER-42") }
        XCTAssertNil(log.ending)
        XCTAssertFalse(log.text.contains("LEAKED-2"), "input for the lost program ran in its replacement")
        let record = try await connection.terminal(terminal.address)
        XCTAssertTrue(record.isLive)
        XCTAssertNotEqual(record.pid, terminal.pid)
    }

    func test_aWriteOverTheHeldLimitArrivesWholeWhileConnected() async throws {
        let terminal = try await runProgram()
        let (attachment, log) = try await attach(terminal)
        await waitUntil("READY", timeout: Self.serverTimeout) { log.text.contains("READY ") }

        attachment.write(Data("take\n".utf8))
        await waitUntil("the program to read raw input", timeout: Self.serverTimeout) { log.text.contains("TAKING") }
        attachment.write(Data(repeating: UInt8(ascii: "x"), count: 2 << 20))
        await waitUntil("all 2 MiB to arrive", timeout: .seconds(30)) { log.text.contains("TOOK:") }
        XCTAssertTrue(log.text.contains("TOOK:2097152"), String(log.text.suffix(80)))
    }

    func test_aWriteRightBeforeDetachStillReachesTheProgram() async throws {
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
