import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// Panes whose programs the server loses with its holder, as a reboot loses them.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerKeepTests: ServedSurfaceSuite {
    private let recorder = LinkStateRecorder()

    @Test func aRelaunchedPaneWaitsForItsKeptTerminalsNewShell() async throws {
        let kept = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag], keep: true))
        try root.setShell("[]")
        try await loseProgram(of: kept.address)
        let server = terminalServer()
        server.attachRetryDelays = Array(repeating: 0.01, count: 5)
        let surface = mountedSurface(delegate: recorder)

        server.reattach(
            surface, to: kept.address, TerminalSurfaceConfig(command: "/bin/sh", workingDirectory: root.scratch),
            labels: [ServerLabel.pane: "7", "owner": tag])
        let pastTheRetries = server.attachRetryDelays.count + 2
        await waitUntil(
            "the pane to keep attaching to a terminal the server still keeps", timeout: Self.serverTimeout
        ) {
            (server.linkForTesting(of: surface)?.attemptsForTesting ?? 0) >= pastTheRetries
                && surface.linkState == .reconnecting
        }
        #expect(!recorder.exited, "the pane gave up on a terminal the server still keeps")
        #expect(server.address(of: surface) == kept.address)

        try root.setShell(#"["/bin/sh"]"#)
        await waitUntil("the pane to attach to the new shell", timeout: Self.serverTimeout) {
            surface.linkState == .connected
        }
        _ = try await root.hc(["send", kept.address, "echo BACK-$((20 + 22))"])
        let grid = try #require(surface.grid)
        let answered = await awaitLine(grid) { $0.contains("BACK-42") }
        #expect(answered != nil, "\(screen(grid).joined(separator: "\n"))")
        #expect(!recorder.exited)
    }
}
