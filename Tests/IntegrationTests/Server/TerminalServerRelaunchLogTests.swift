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
}
