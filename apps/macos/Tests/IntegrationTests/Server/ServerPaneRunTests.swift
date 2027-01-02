import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// `zen pane run` starts its helper through the server, which sends its first task and holds its wait.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerPaneRunTests: ServerSuite {
    // Reports idle, takes its task, then reports working only once the test sends `go`, and done after that.
    private static let agent = #"""
        printf '\033]7501;state=idle\033\\'; read task; read go; printf '\033]7501;state=working\033\\'; \
        printf '\033]7501;state=done\033\\'; exec cat
        """#

    private static let waitSeconds = Int(serverTimeout.components.seconds)

    // The fixtures stay idle after a task and report blocked once, so neither server window needs waiting out.
    override class var serverEnvironment: [String: String] {
        ["HC_STARTED_MS": "0", "HC_SETTLE_MS": "0", "HC_BLOCK_SETTLE_MS": "0"]
    }

    private func parent() async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", #"printf '\033]7501;state=working\033\\'; exec cat"#], cwd: "/tmp",
                labels: ["owner": "zen-1170-tests"]))
    }

    @Test func aParentWaitsForItsLocalAndRemoteHelpers() async throws {
        let lead = try await parent()
        try await checkKilledChild(of: lead)
        try await checkFirstTask(of: lead)
        try await checkKeptTask(of: lead)
        try await checkRemoteChildren(of: lead)
    }

    private func checkFirstTask(of lead: ServerTerminal) async throws {
        let task = "review the auth module"
        var request = TerminalRunRequest(
            argv: ["/bin/sh", "-c", Self.agent], cwd: "/tmp", labels: ["owner": "zen-1170-tests"],
            columns: 80, rows: 24)
        request.setParent(lead.address)
        request.task = task
        let run = try await connection.run(request)

        let waiting = Task { [connection] in
            try await connection.wait(on: run.address, seconds: Self.waitSeconds, caller: lead.address)
        }
        defer { waiting.cancel() }
        #expect(run.firstTask?.sent == true)
        let read = try await connection.readSinceTask(run.address)
        #expect(read.text.contains(task), Comment(rawValue: read.text))
        _ = try await connection.send(TerminalSendRequest(text: "go", enter: true), to: run.address)

        let done = try await waiting.value
        #expect(done.reason == "status")
        #expect(
            done.status == "done", "the wait ended on the helper's startup report: \(String(describing: done.status))")
    }

    private func checkKeptTask(of lead: ServerTerminal) async throws {
        let prompt = #"""
            echo 'trust this folder?'; printf '\033]7501;state=blocked\033\\'; read answer; \
            printf '\033]7501;state=idle\033\\'; read task; echo "got $task"; printf '\033]7501;state=working\033\\'; \
            printf '\033]7501;state=done\033\\'; exec cat
            """#
        var request = TerminalRunRequest(argv: ["/bin/sh", "-c", prompt], cwd: "/tmp", columns: 80, rows: 24)
        request.setParent(lead.address)
        request.task = "review"
        let run = try await connection.run(request)

        #expect(run.firstTask?.kept == true)
        #expect(run.firstTask?.text?.contains("trust this folder?") == true)
        var answer = TerminalSendRequest(text: "yes", enter: true)
        answer.force = true
        _ = try await connection.send(answer, to: run.address)
        await waitUntil("the kept task", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(run.address))?.firstTask?.sent == true
        }
    }

    private func checkRemoteChildren(of lead: ServerTerminal) async throws {
        let air = try TestServerRoot()
        defer { air.end() }
        let line = try StandInLine(air)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "air"]) == 0)
        var request = TerminalRunRequest(
            argv: ["/bin/sh", "-c", "read go; exit 3"], cwd: air.scratch.path, labels: ["owner": "zen-1122-tests"])
        request.on = "air"
        request.setParent(lead.address)
        let waited = try await connection.run(request).address
        request.argv = ["/bin/sh", "-c", "exit 4"]
        let unwaited = try await connection.run(request).address

        let waiting = Task { [connection] in
            try await connection.wait(on: waited, fromStart: true, seconds: Self.waitSeconds, caller: lead.address)
        }
        _ = try await connection.send(TerminalSendRequest(text: "go", enter: true), to: waited)
        let wait = try await waiting.value

        #expect(wait.exitCode == 3)
        let unwaitedThere = try #require(unwaited.split(separator: "/").last.map(String.init))
        await waitUntil("the note from the helper on air", timeout: Self.serverTimeout) {
            (try? await self.connection.read(lead.address, lines: 200).text)?.contains(unwaitedThere) == true
        }
        let waitedThere = try #require(waited.split(separator: "/").last.map(String.init))
        let screen = try await connection.read(lead.address, lines: 200).text
        #expect(!screen.contains("\(waitedThere) "), Comment(rawValue: screen))
    }

    private func checkKilledChild(of lead: ServerTerminal) async throws {
        var request = TerminalRunRequest(argv: ["/bin/cat"], cwd: "/tmp")
        request.setParent(lead.address)
        let helper = try await connection.run(request)

        _ = try await connection.kill(helper.address, caller: lead.address, byUser: false)

        let wait = try await connection.wait(
            on: nil, children: "any", seconds: Self.waitSeconds, caller: lead.address)
        #expect(wait.children.isEmpty)
    }
}
