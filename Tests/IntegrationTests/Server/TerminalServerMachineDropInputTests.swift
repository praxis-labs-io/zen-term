import AppKit
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// Typing into a pane whose machine is down goes to this Mac's server only when that server holds it.
@MainActor
@Suite(.leakChecked, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerMachineDropInputTests {
    @Test func typingWhileItsMachineIsDown_reachesOnlyAServerThatHoldsIt() async throws {
        let root = try TestServerRoot()
        let connection = ServerConnection(endpoint: root.endpoint)
        try await connection.connect()
        let server = root.terminalServer()
        let terminal = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "while read l; do echo got-$l; done"], cwd: root.scratch.path))
        _ = NSApplication.shared
        let surface = GhosttySurface()
        server.reattach(surface, to: terminal.address, TerminalSurfaceConfig(command: "/bin/sh"), labels: [:])
        await waitUntil("the surface to show its terminal", timeout: .seconds(20)) { surface.isStarted }
        let link = try #require(server.linkForTesting(of: surface))
        let screen = { (try? await connection.read(terminal.address, lines: 0)) ?? "" }
        link.surfaceWrote(Data("bound\r".utf8))
        await waitUntil("the stream to carry typing", timeout: .seconds(20)) { await screen().contains("got-bound") }
        #expect(server.connection.holdsInputAcrossMachineDrops)
        link.machineWentOffline("air", at: server.connection.streamPosition)

        server.connection.setHoldsInputForTesting(false)
        link.surfaceWrote(Data("dropped\r".utf8))
        server.connection.setHoldsInputForTesting(true)
        link.surfaceWrote(Data("held\r".utf8))

        await waitUntil("the held key to reach the terminal", timeout: .seconds(20)) {
            await screen().contains("got-held")
        }
        let shown = await screen()
        #expect(!shown.contains("got-dropped"), "\(shown)")
        surface.terminate(by: .agent)
        connection.close()
        root.end()
    }
}
