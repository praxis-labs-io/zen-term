import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerProgramStatusTests {
    private static let reporter = #"""
        r(){ printf '\033]7501;%s\033\\' "$1"; }
        r state=working; r state=done; r state=blocked:kind=question:app=claude-code
        while [ ! -e "$NEXT" ]; do sleep 0.05; done; r state=working:app=claude-code; read -r _
        """#

    @Test func aTerminalNoSurfaceShows_reportsItsStatus_hereAndOnAnAddedMachine_throughItsOutage() async throws {
        let root = try TestServerRoot()
        let standIn = try TestServerRoot()
        defer {
            root.end()
            standIn.end()
        }
        let connection = root.connection()
        let server = root.terminalServer()
        var changes = 0
        server.onProgramStatusesChanged = { changes += 1 }
        _ = try await server.liveTerminals()
        try await connection.connect()
        let line = try StandInLine(standIn)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "standin"]) == 0)

        let next = root.scratch.appendingPathComponent("next")
        let here = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", Self.reporter], cwd: root.scratch.path, environment: ["NEXT": next.path]))
        var remote = TerminalRunRequest(
            argv: ["/bin/sh", "-c", Self.reporter], cwd: standIn.scratch.path, environment: ["NEXT": next.path])
        remote.on = "standin"
        let there = try await connection.run(remote)
        #expect(there.address.hasPrefix("standin/"))

        await waitUntil("both blocked reports", timeout: .seconds(15)) {
            [here, there].allSatisfy { server.programStatuses[$0.address]?.status?.state == .blocked(.question) }
        }
        #expect(server.programStatuses[here.address]?.turn == 1)
        #expect(server.programStatuses[there.address]?.status?.app == "claude-code")
        #expect(changes > 0)
        let pane = StreamLog()
        let viewer = try await connection.attach(there.address, columns: 80, rows: 24) { pane.record($0) }
        defer { viewer.detach() }
        await waitUntil("the stand-in's blocked report in a pane's stream", timeout: .seconds(15)) {
            pane.text.contains("\u{1b}]7501;state=blocked:kind=question:app=claude-code")
        }

        try line.drop()
        await waitUntil("the stand-in to go offline", timeout: .seconds(15)) {
            server.machines.first { $0.name == "standin" }?.state.isOffline == true
        }
        #expect(server.programStatuses[there.address]?.status?.state == .blocked(.question))

        FileManager.default.createFile(atPath: next.path, contents: nil)
        await waitUntil("the report here to move on", timeout: .seconds(15)) {
            server.programStatuses[here.address]?.status?.state == .working
        }
        #expect(server.programStatuses[there.address]?.status?.state == .blocked(.question))

        try line.restore()
        _ = try await connection.connectMachine(named: "standin")
        await waitUntil("the stand-in's report after it reconnects", timeout: .seconds(15)) {
            server.programStatuses[there.address]?.status?.state == .working
        }
        await waitUntil("the working report in the pane's stream after it reattaches", timeout: .seconds(15)) {
            pane.text.contains("\u{1b}]7501;state=working:app=claude-code")
        }

        server.end(here.address)
        await waitUntil("the ended terminal's status to clear", timeout: .seconds(15)) {
            server.programStatuses[here.address] == nil
        }
    }
}

// The `machine add --via` command that reaches a second server core on this Mac, over a line the test can cut and restore.
private struct StandInLine {
    let via: URL
    private let pidFile: URL
    private let refusal: URL

    init(_ standIn: TestServerRoot) throws {
        via = standIn.url.appendingPathComponent("via")
        pidFile = standIn.url.appendingPathComponent("line.pid")
        refusal = standIn.url.appendingPathComponent("offline")
        let bin = standIn.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: bin.appendingPathComponent(standIn.endpoint.executable.lastPathComponent),
            withDestinationURL: standIn.endpoint.executable)
        var exports = standIn.endpoint.environment
        exports["HC_SESSION"] = standIn.endpoint.session
        exports["HC_APPLICATIONS"] = standIn.url.path
        exports["HOME"] = standIn.scratch.path
        let assignments = exports.sorted { $0.key < $1.key }.map { "export \($0.key)='\($0.value)'" }
        let script =
            (["#!/bin/sh", "[ -e '\(refusal.path)' ] && exit 1"] + assignments + [
                "export PATH='\(bin.path)':\"$PATH\"", "echo $$ > '\(pidFile.path)'", "exec sh -c \"$1\"",
            ]).joined(separator: "\n")
        try Data(script.utf8).write(to: via)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: via.path)
    }

    func drop() throws {
        FileManager.default.createFile(atPath: refusal.path, contents: nil)
        let text = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, SIGKILL) == 0)
    }

    func restore() throws {
        try FileManager.default.removeItem(at: refusal)
    }
}
