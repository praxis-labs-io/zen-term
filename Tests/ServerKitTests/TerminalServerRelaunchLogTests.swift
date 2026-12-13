import AppKit
import AppLog
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerRelaunchLogTests: ServedSurfaceSuite {
    // Captured before any test here swaps the sink, so a deinit that runs after the next test's init restores nothing.
    private static let appSink = Log.fileSink
    private let sink: LogFileSink
    private let logs: URL

    override init() async throws {
        logs = FileManager.default.temporaryDirectory.appendingPathComponent(
            "relaunch-log-\(UUID().uuidString.prefix(6).lowercased())", isDirectory: true)
        sink = LogFileSink(directory: logs, fileName: "zen-term.log", maxBytes: 1 << 20, maxFiles: 1)
        _ = Self.appSink
        try await super.init()
        Log.fileSink = sink
    }

    isolated deinit {
        if Log.fileSink === sink { Log.fileSink = Self.appSink }
        try? FileManager.default.removeItem(at: logs)
    }

    private func logged() -> [String] {
        Log.fileSink?.flush()
        let text = try? String(contentsOf: logs.appendingPathComponent("zen-term.log"), encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    private func ended(_ address: String) async throws -> ServerTerminal {
        var record: ServerTerminal?
        await waitUntil("\(address) to end", timeout: Self.serverTimeout) {
            record = try? await self.connection.terminal(address)
            return record?.isLive == false
        }
        return try #require(record)
    }

    @Test func aRelaunchReattachesARunningTerminal_closesAnExitedOne_andStartsALostOrUnknownOneFresh() async throws {
        let lost = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        kill(try await root.holderPID(), SIGKILL)
        let lostRecord = try await ended(lost.address)
        #expect(lostRecord.reason == "holder_lost")
        let live = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        let exited = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "echo LEFT-$((40 + 2))"], cwd: root.scratch.path, labels: ["owner": tag]))
        let exitedRecord = try await ended(exited.address)
        #expect(exitedRecord.reason == "exited")
        let server = terminalServer()
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)
        let recorders = (0..<4).map { _ in LinkStateRecorder() }
        let surfaces = recorders.map { mountedSurface(delegate: $0) }

        let addresses = [live.address, exited.address, lost.address, "t9zz"]
        var askedToRerun: [String] = []
        for (index, address) in addresses.enumerated() {
            server.reattach(
                surfaces[index], to: address, config, labels: [ServerLabel.pane: "\(41 + index)", "owner": tag],
                rerun: {
                    askedToRerun.append(address)
                    return nil
                })
        }

        let summary = "relaunch: 1 reattached, 2 started fresh, 0 ran directly, 1 closed, 0 failed"
        await waitUntil("the relaunch summary", timeout: Self.serverTimeout) {
            self.logged().contains { $0.contains(summary) }
        }
        let lines = logged()
        #expect(lines.contains { $0.contains("relaunch: pane 41 reattached: \(live.address)") })
        #expect(lines.contains { $0.contains("relaunch: pane 42 closed:") })
        #expect(lines.contains { $0.contains("relaunch: pane 43 started fresh:") })
        #expect(lines.contains { $0.contains("relaunch: pane 44 started fresh:") })
        #expect(lines.contains { $0.contains("pane 41 attached \(live.address) at ") && $0.contains(" ms") })
        #expect(lines.contains { $0.contains("[server]") && $0.contains(" reached, version ") })
        await waitUntil("the pane of an exited program to close", timeout: Self.serverTimeout) {
            recorders[1].exited
        }
        let left = try #require(surfaces[1].grid)
        #expect(screen(left).contains("LEFT-42"), Comment(rawValue: screen(left).joined(separator: "\n")))
        #expect(recorders.map(\.exited) == [false, true, false, false])
        #expect(askedToRerun == [exited.address], "a pane whose program did not end asked for a rerun")
        #expect(server.address(of: surfaces[2]) != nil)
        #expect(server.address(of: surfaces[2]) != lost.address)
        #expect(server.address(of: surfaces[3]) != nil)
    }

    @Test func aRestoredPaneWhoseTerminalWasLost_startsFreshOnceAnUnreachableServerAnswers() async throws {
        let lost = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        kill(try await root.holderPID(), SIGKILL)
        let record = try await ended(lost.address)
        #expect(record.reason == "holder_lost")

        try await expectStartsFresh(reattachingTo: lost.address)
    }

    @Test func aRestoredPaneWhoseProgramExited_closesOnceAnUnreachableServerAnswers() async throws {
        let exited = try await connection.run(
            TerminalRunRequest(argv: ["/usr/bin/true"], cwd: root.scratch.path, labels: ["owner": tag]))
        let record = try await ended(exited.address)
        #expect(record.reason == "exited")
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: exited.address, config)

        #expect(pane.exited, Comment(rawValue: pane.lines.joined(separator: "\n")))
        #expect(pane.address == nil)
        #expect(pane.freshStarts == 0)
        #expect(
            pane.lines.contains { $0.contains("relaunch: pane 9 closed: \(exited.address) ended before it attached") },
            Comment(rawValue: pane.lines.joined(separator: "\n")))
    }

    @Test func aRestoredPaneWhoseProgramExitedOnAnOfflineMachine_runsItsRerunOnceTheMachineConnects() async throws {
        let standIn = try TestServerRoot()
        defer { standIn.end() }
        let line = try StandInLine(standIn)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "standin"]) == 0)
        var ending = TerminalRunRequest(argv: ["/usr/bin/true"], cwd: standIn.scratch.path, labels: ["owner": tag])
        ending.on = "standin"
        let exited = try await connection.run(ending)
        #expect(try await ended(exited.address).reason == "exited")
        let server = terminalServer()
        _ = try await server.liveTerminals()
        try line.drop()
        await waitUntil("the stand-in to go offline", timeout: Self.serverTimeout) {
            server.machines.first { $0.name == "standin" }?.state.isOffline == true
        }
        var shell = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: standIn.scratch)
        shell.machine = "standin"
        var recipe = shell
        recipe.command = "/bin/sh"
        recipe.args = ["-c", "echo RERUN-$((40 + 2)); exec sleep 300"]
        var reruns = 0
        var replacements: [[String]] = []
        let surface = mountedSurface(delegate: nil)

        server.reattach(
            surface, to: exited.address, shell, labels: [ServerLabel.pane: "9", "owner": tag],
            onFreshLaunch: { replacements.append($0.args) },
            rerun: {
                reruns += 1
                return recipe
            })
        await waitUntil("an attach while the stand-in is offline", timeout: Self.serverTimeout) {
            (server.linkForTesting(of: surface)?.attemptsForTesting ?? 0) > 0
        }
        #expect(reruns == 0, "the pane asked for a rerun before its machine said the program ended")
        try line.restore()
        _ = try await connection.connectMachine(named: "standin")

        await waitUntil("the recipe command to rerun", timeout: Self.serverTimeout) {
            surface.text(lastLines: 20)?.contains("RERUN-42") == true
        }
        let rerun = try #require(server.address(of: surface))
        #expect(rerun.hasPrefix("standin/") && rerun != exited.address)
        #expect(try await connection.terminal(rerun).isLive)
        #expect(reruns == 1)
        #expect(replacements == [recipe.args])
        #expect(logged().contains { $0.contains("relaunch: pane 9 started fresh: \(rerun)") })
    }

    @Test func aRestoredPaneWhoseTerminalIsUnknown_startsFreshOnceAnUnreachableServerAnswers() async throws {
        try await expectStartsFresh(reattachingTo: "t9zzzz")
    }

    @Test func aRestoredPaneWhoseFreshTerminalCannotSpawn_endsAndLogsWhy() async throws {
        let missing = root.scratch.appendingPathComponent("missing")
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: missing)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: "t9zzzz", config)

        #expect(pane.exited, Comment(rawValue: pane.lines.joined(separator: "\n")))
        #expect(pane.address == nil)
        #expect(
            pane.lines.contains {
                $0.contains("relaunch: pane 9 failed: no fresh terminal started in place of t9zzzz")
            }, Comment(rawValue: pane.lines.joined(separator: "\n")))
    }

    @Test func aRestoredPaneWhoseFreshRunAlreadyStarted_showsThatTerminalAndRunsNoSecond() async throws {
        let labels = [ServerLabel.pane: "9", "owner": tag]
        let stranded = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: labels))
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: "t9zzzz", config)

        #expect(pane.address == stranded.address, Comment(rawValue: pane.lines.joined(separator: "\n")))
        #expect(pane.freshStarts == 0)
        let live = try await connection.terminals(labels: labels).filter(\.isLive)
        #expect(live.map(\.address) == [stranded.address])
    }

    private func expectStartsFresh(
        reattachingTo address: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: address, config)

        let log = pane.lines.joined(separator: "\n")
        #expect(!pane.exited, "the restored pane ended instead of starting fresh", sourceLocation: sourceLocation)
        #expect(pane.state == .connected, sourceLocation: sourceLocation)
        #expect(pane.freshStarts == 1, sourceLocation: sourceLocation)
        let started = try #require(pane.address, "the pane shows no terminal", sourceLocation: sourceLocation)
        #expect(started != address, sourceLocation: sourceLocation)
        let isLive = try await connection.terminal(started).isLive
        #expect(isLive, "\(started) is not running", sourceLocation: sourceLocation)
        #expect(
            pane.lines.contains { $0.contains("relaunch: pane 9 started fresh: \(started)") }, Comment(rawValue: log),
            sourceLocation: sourceLocation)
    }

    private struct RelaunchedPane {
        var exited: Bool
        var state: TerminalLinkState?
        var address: String?
        var lines: [String]
        var freshStarts: Int
    }

    // The server's executable fails until `reachable` exists, so the relaunch lookup ends in a link error.
    private func relaunchedOnceAnUnreachableServerAnswers(
        reattachingTo address: String, _ config: TerminalSurfaceConfig
    ) async throws -> RelaunchedPane {
        let reachable = root.url.appendingPathComponent("reachable")
        let executable = root.url.appendingPathComponent("unreachable-hc")
        let script = """
            #!/bin/sh
            [ -f '\(reachable.path)' ] || exit 1
            exec '\(TestServerRoot.executable.path)' "$@"

            """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let server = TerminalServer(
            executable: executable, session: root.endpoint.session, environment: root.endpoint.environment)
        self.server = server
        let recorder = LinkStateRecorder()
        let surface = mountedSurface(delegate: recorder)

        var freshStarts = 0
        server.reattach(
            surface, to: address, config, labels: [ServerLabel.pane: "9", "owner": tag],
            onFreshLaunch: { _ in freshStarts += 1 })
        await waitUntil("the lookup to fail on the link", timeout: Self.serverTimeout) {
            recorder.states.last == .reconnecting
        }
        server.linkForTesting(of: surface)?.surfaceWrote(Data("typed-for-the-gone-terminal\r".utf8))
        FileManager.default.createFile(atPath: reachable.path, contents: Data())

        await waitUntil("the relaunch to settle", timeout: Self.serverTimeout) {
            recorder.exited
                || (recorder.states.last == .connected && self.logged().contains { $0.contains("relaunch: pane 9 ") })
        }
        if recorder.states.last == .connected, !recorder.exited {
            server.linkForTesting(of: surface)?.surfaceWrote(Data("zen-typed-later\r".utf8))
            await waitUntil("input typed after the relaunch to echo", timeout: Self.serverTimeout) {
                self.shows("zen-typed-later", surface)
            }
        }
        #expect(
            !shows("typed-for-the-gone-terminal", surface), "input typed for the gone terminal reached the fresh one")
        let pane = RelaunchedPane(
            exited: recorder.exited, state: recorder.states.last, address: server.address(of: surface),
            lines: logged(), freshStarts: freshStarts)
        server.close()
        return pane
    }

    private func shows(_ text: String, _ surface: GhosttySurface) -> Bool {
        surface.grid.map { screen($0).contains { $0.contains(text) } } ?? false
    }
}
