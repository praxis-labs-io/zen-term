import AppKit
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane reattaching to a terminal the server no longer has: a restored pane starts fresh, an adoption ends.
@MainActor
@Suite(
    .leakChecked,
    .serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)), .testServer
)
struct TerminalServerGoneReattachTests {
    private static let serverTimeout = TestServerRoot.answerTimeout
    private static let gone = "t999999"

    private func live(_ connection: ServerConnection) async throws -> [ServerTerminal] {
        try await connection.connect()
        return try await connection.terminals().filter(\.isLive)
    }

    private func reattaching(
        _ server: TerminalServer, in folder: URL, labels: [String: String], startingFreshWhenGone: Bool,
        onFreshLaunch: ((TerminalSurfaceConfig) -> Void)? = nil
    ) -> GhosttySurface {
        _ = NSApplication.shared
        let surface = GhosttySurface()
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: folder)
        server.reattach(
            surface, to: Self.gone, config, labels: labels, startingFreshWhenGone: startingFreshWhenGone,
            onFreshLaunch: onFreshLaunch)
        return surface
    }

    @Test func aRestoredPaneWhoseTerminalIsGone_startsAFreshOneInItsFolder() async throws {
        let root = try #require(TestServerRoot.current)
        let connection = ServerConnection(endpoint: root.endpoint)
        defer { connection.close() }
        let server = root.terminalServer()
        let folder = root.scratch.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var freshFolders: [URL?] = []
        let surface = reattaching(
            server, in: folder, labels: [ServerLabel.pane: "41"], startingFreshWhenGone: true,
            onFreshLaunch: { freshFolders.append($0.workingDirectory) })
        defer { surface.terminate(by: .agent) }

        await waitUntil("a fresh terminal", timeout: Self.serverTimeout) {
            let count = try await live(connection).count
            return server.address(of: surface) != nil && count == 1
        }
        let fresh = try #require(try await live(connection).first)
        #expect(server.address(of: surface) == fresh.address)
        #expect(fresh.address != Self.gone)
        #expect(
            URL(fileURLWithPath: fresh.cwd).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path,
            "the fresh terminal did not start in the pane's folder")
        #expect(fresh.labels[ServerLabel.pane] == "41")
        #expect(freshFolders == [folder])
    }

    @Test func anAdoptionWhoseTerminalEndedBeforeItAttached_startsNoShell() async throws {
        let root = try #require(TestServerRoot.current)
        let connection = ServerConnection(endpoint: root.endpoint)
        defer { connection.close() }
        let server = root.terminalServer()

        var startedFresh = false
        let surface = reattaching(
            server, in: root.scratch, labels: [:], startingFreshWhenGone: false,
            onFreshLaunch: { _ in startedFresh = true })
        defer { surface.terminate(by: .agent) }
        #expect(server.serves(surface))

        await waitUntil("the adoption to give up on the gone terminal", timeout: Self.serverTimeout) {
            !server.serves(surface)
        }
        #expect(try await live(connection).isEmpty, "a shell started in place of the terminal that ended")
        #expect(!startedFresh)
    }
}
