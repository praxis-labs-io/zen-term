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

    private func parent() async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", #"printf '\033]7501;state=working\033\\'; exec cat"#], cwd: "/tmp",
                labels: ["owner": "zen-1170-tests"]))
    }

    private func helper(of parent: ServerTerminal, running script: String, task: String? = nil) async throws
        -> ServerRun
    {
        var request = TerminalRunRequest(
            argv: ["/bin/sh", "-c", script], cwd: "/tmp", labels: ["owner": "zen-1170-tests"], columns: 80, rows: 24)
        request.setParent(parent.address)
        request.task = task
        return try await connection.started(request)
    }

    @Test func aTaskTheRunSent_isWhereReadSinceTaskBegins() async throws {
        let lead = try await parent()
        let run = try await helper(of: lead, running: Self.agent, task: "review the auth module")

        #expect(run.firstTask == ServerRun.FirstTask(sent: true))
        let read = try await connection.readSinceTask(run.terminal.address)
        #expect(read.text.contains("review the auth module"), Comment(rawValue: read.text))
    }

    @Test func aWaitRightAfterARunWithATask_waitsForTheTasksTurn() async throws {
        let lead = try await parent()
        let run = try await helper(of: lead, running: Self.agent, task: "review the auth module")

        let waiting = Task { [connection] in
            try await connection.wait(on: run.terminal.address, seconds: Self.waitSeconds, caller: lead.address)
        }
        _ = try await connection.send(TerminalSendRequest(text: "go", enter: true), to: run.terminal.address)

        let done = try await waiting.value
        #expect(done.reason == "status")
        #expect(
            done.status == "done", "the wait ended on the helper's startup report: \(String(describing: done.status))")
    }

    @Test func aHelperRunOnAnotherMachine_isTheCallersChild_answersItsWaitHere_andNotesItsParentHere() async throws {
        let air = try TestServerRoot()
        defer { air.end() }
        let line = try StandInLine(air)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "air"]) == 0)
        let lead = try await parent()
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
            (try? await self.connection.read(lead.address, lines: 200))?.contains(unwaitedThere) == true
        }
    }

    @Test func aParentHoldingTheRunsWait_getsNoNoteOfIt() async throws {
        let lead = try await parent()
        let waited = try await helper(of: lead, running: "read go; exit 3")
        let unwaited = try await helper(of: lead, running: "exit 4")
        let waiting = Task { [connection] in
            try await connection.wait(
                on: waited.terminal.address, fromStart: true, seconds: Self.waitSeconds, caller: lead.address)
        }
        _ = try await connection.send(TerminalSendRequest(text: "go", enter: true), to: waited.terminal.address)

        let wait = try await waiting.value
        #expect(wait.reason == "exit")
        #expect(wait.exitCode == 3)
        await waitUntil("the note of the helper no one waited on", timeout: Self.serverTimeout) {
            (try? await self.connection.read(lead.address, lines: 200))?.contains(unwaited.terminal.address) == true
        }
        let screen = try await connection.read(lead.address, lines: 200)
        #expect(!screen.contains("\(waited.terminal.address) "), Comment(rawValue: screen))
    }

    @Test func aHelperItsParentKilled_isNoNewsToTheParentsChildrenWait() async throws {
        let lead = try await connection.run(
            TerminalRunRequest(argv: ["/bin/cat"], cwd: "/tmp", labels: ["owner": "zen-1208-tests"]))
        let helper = try await helper(of: lead, running: "exec cat")

        _ = try await connection.kill(helper.terminal.address, caller: lead.address, byUser: false)

        let wait = try await connection.wait(
            on: nil, children: "any", seconds: Self.waitSeconds, caller: lead.address)
        #expect(wait.children.isEmpty, "the wait answered with the killed helper: \(wait.children)")
    }
}
