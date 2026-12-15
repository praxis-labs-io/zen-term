import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

// An `hc` stand-in whose core answers hello, records what it is sent, and sends only the frames the test writes to its
// FIFO.
@Suite(.leakChecked)
struct ServerCallDeadlineTests {
    private struct Armed {
        let seconds: TimeInterval
        let fire: @Sendable () -> Void
    }

    // Its group's leader reads stdin, so it lives until `close` signals the whole group, whenever the FIFO closes.
    private final class Core {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-silent-\(UUID().uuidString)")
        var endpoint: ServerEndpoint { ServerEndpoint(executable: folder.appendingPathComponent("hc")) }
        var replies: URL { folder.appendingPathComponent("replies") }
        var received: URL { folder.appendingPathComponent("received") }

        init() throws {
            let status = #"{"version":"1.0.0","pid":1,"uptime_ms":5,"live":0,"holders":[]}"#
            let hello = #"{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":true}}"#
            let script = """
                #!/bin/sh
                case "$*" in
                --version) echo "hc 1.0.0" ;;
                "server status --json") echo '\(status)' ;;
                connect*) read hello; echo '\(hello)'; cat '\(replies.path)' & exec cat > '\(received.path)' ;;
                esac
                """
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard mkfifo(replies.path, 0o600) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            let executable = folder.appendingPathComponent("hc")
            try Data(script.utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        static func reply(_ id: Int, _ body: String) -> Data {
            let payload = Data(#"{"jsonrpc":"2.0","id":\#(id),\#(body)}"#.utf8)
            return ServerFrame(channel: 0, kind: .data, payload: payload).encoded
        }
    }

    @Test func aCoreSilentAfterHello_timesEachCallOut_closesALateChannel_andResubscribes() async throws {
        let core = try Core()
        let armed = OSAllocatedUnfairLock<[Armed]>(initialState: [])
        let bundled = RunningExecutable(
            path: core.endpoint.executable.path, file: FileIdentity(path: core.endpoint.executable.path))
        let connection = ServerConnection(
            endpoint: core.endpoint, generation: 1, executableOf: { _ in bundled },
            callTimer: { seconds, fire in armed.withLock { $0.append(Armed(seconds: seconds, fire: fire)) } })
        defer { connection.close() }
        try await connection.connect()
        let replies = try #require(FileHandle(forWritingAtPath: core.replies.path))
        defer { try? replies.close() }

        let unanswered = Task { try await connection.terminals() }
        await waitUntil("the listing to arm its deadline") { armed.withLock { $0.count == 1 } }
        let deadline = try #require(armed.withLock { $0.first })
        deadline.fire()

        #expect(deadline.seconds == ServerCallDeadline.onThisServer)
        await #expect(throws: ServerError.timedOut(method: "terminal.list", seconds: deadline.seconds)) {
            try await unanswered.value
        }

        let answered = Task { try await connection.terminals() }
        await waitUntil("the second listing to arm its deadline") { armed.withLock { $0.count == 2 } }
        try replies.write(contentsOf: Core.reply(1, #""result":{"channel":5}"#))
        try replies.write(contentsOf: Core.reply(2, #""result":{"terminals":[]}"#))

        #expect(try await answered.value.isEmpty)
        let close = ServerFrame(channel: 5, kind: .close).encoded
        await waitUntil("the late reply's channel to close") {
            (try? Data(contentsOf: core.received))?.range(of: close) != nil
        }

        connection.watchTerminals(.init())
        await waitUntil("the watch to arm its subscribe's deadline") { armed.withLock { $0.count == 3 } }
        armed.withLock { $0[2] }.fire()
        await waitUntil("a timed-out subscribe to subscribe again") { armed.withLock { $0.count == 4 } }
    }

    @Test func eachCallsDeadline_coversWhatTheServerMaySpendOnIt() {
        let onThisServer = ServerCallDeadline.onThisServer
        let onAMachine = ServerCallDeadline.forwarding + onThisServer

        #expect(ServerCallDeadline.seconds(for: "terminal.kill", ["terminal": "t1"]) == onThisServer)
        #expect(ServerCallDeadline.seconds(for: "doc.get", ["name": "layout"]) == onThisServer)
        #expect(ServerCallDeadline.seconds(for: "doc.set", ["name": "layout", "on": "box"]) == onAMachine)
        #expect(ServerCallDeadline.seconds(for: "terminal.kill", ["terminal": "box/t1"]) == onAMachine)
        #expect(ServerCallDeadline.seconds(for: "machine.exec", ["argv": ["true"], "timeout": 120.0]) == 200)
        #expect(ServerCallDeadline.seconds(for: "machine.connect", ["machine": "box"]) == 45)
        #expect(ServerCallDeadline.seconds(for: "terminal.wait", ["terminal": "t1", "timeout": 90.0]) == 105)
        #expect(ServerCallDeadline.seconds(for: "terminal.wait", ["children": "all", "timeout": 90.0]) == 165)
        #expect(ServerCallDeadline.seconds(for: "folder.watch", ["folder": "/site", "timeout": 30.0]) == 45)
        #expect(ServerCallDeadline.seconds(for: "app.call", ["on": "mac", "timeout": 40.0]) == 115)
        #expect(ServerCallDeadline.seconds(for: "terminal.send", ["terminal": "t1", "text": "hi"]) == 75)
        #expect(
            ServerCallDeadline.seconds(for: "terminal.send", ["terminal": "t1", "wait": true, "timeout": 90.0]) == 165)
    }
}
