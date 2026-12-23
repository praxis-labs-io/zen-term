import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerLabelTests: ServedSurfaceSuite {
    @Test func labelsSetOnAStartingAndARunningTerminalReachItAndKeepTheOthers() async throws {
        let server = terminalServer()
        let surface = mountedSurface(delegate: nil)
        server.start(
            surface,
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 300"], workingDirectory: root.scratch),
            labels: ["owner": tag, ServerLabel.workspace: "source"])

        server.label(surface, [ServerLabel.workspace: "starting"])

        let address = try #require(await server.launchedAddress(of: surface))
        await waitUntil("the label sent while starting", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(address).labels[ServerLabel.workspace]) == "starting"
        }
        server.label(surface, [ServerLabel.workspace: "overtaken"])
        server.label(surface, [ServerLabel.workspace: "running"])
        await waitUntil("the label sent while running", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(address).labels[ServerLabel.workspace]) == "running"
        }
        #expect(try await connection.terminal(address).labels["owner"] == tag)

        server.label(surface, ["owner": ""])
        await waitUntil("the cleared label to drop", timeout: Self.serverTimeout) {
            guard let terminal = try? await self.connection.terminal(address) else { return false }
            return terminal.labels["owner"] == nil && terminal.labels[ServerLabel.workspace] == "running"
        }
    }
}
