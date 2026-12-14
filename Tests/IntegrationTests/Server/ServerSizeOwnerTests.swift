import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane another viewer sizes draws that viewer's grid and names it, and keeps telling the server its own size.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class ServerSizeOwnerTests: ServedSurfaceSuite {
    @Test func aPaneDrawsTheGridAnotherViewerSets_andTakesTheSizeBackWhenTypedInto() async throws {
        let (surface, grid) = try await served("printf 'READY\\n'; exec sleep 100")
        _ = await awaitLine(grid) { $0 == "READY" }
        let terminal = try #require(try await connection.terminals(labels: ["owner": tag]).first)
        let own = try #require(surface.laidOutGridSize)
        let probe = try await connection.attach(terminal.address, columns: 50, rows: 20) { _ in }
        attachments.append(probe)
        probe.write(Data("x".utf8))

        await waitUntil("the pane to draw the probe's grid", timeout: Self.serverTimeout) {
            (grid as? GhosttyGrid)?.size.map { $0 == (50, 20) } ?? false
        }
        await waitUntil("the pane to name who sizes it", timeout: Self.serverTimeout) {
            surface.sizeOwner == .anotherWindow
        }
        #expect(await columns(of: terminal) == 50)

        surface.focus()
        surface.setFocused(true)
        surface.paste("y")
        await waitUntil("the pane typed into to take its own size back", timeout: Self.serverTimeout) {
            await self.columns(of: terminal) == own.columns
        }
        await waitUntil("the pane to draw its own grid", timeout: Self.serverTimeout) {
            (grid as? GhosttyGrid)?.size.map { $0 == own } ?? false
        }
        #expect(surface.sizeOwner == nil)
    }

    private func columns(of terminal: ServerTerminal) async -> Int? {
        try? await connection.terminal(terminal.address).columns
    }
}
