import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A suite's surfaces in a real window, showing terminals of its test's `.testServer` root and closed with the suite.
@MainActor
class ServedSurfaceSuite: ServerSuite {
    nonisolated static let prerequisites = ConditionTrait.enabled(
        if: serverIsBuilt && TerminalKitResources.ghosttyResourcesPath != nil,
        "build ZenTerm Server with bin/build-zenterm-server and stage the ghostty resources to run the server tests")

    let tag = UUID().uuidString.prefix(6).lowercased()
    var server: TerminalServer?
    var attachments: [ServerAttachment] = []
    let host = SurfaceHostSuite()

    // The trait's `root.end()` closes the connection and servers, whenever this runs. `host` ends the surfaces after.
    isolated deinit {
        server?.detachAll()
        for attachment in attachments { attachment.detach() }
    }

    func terminalServer() -> TerminalServer {
        let server = root.terminalServer()
        self.server = server
        return server
    }

    func mountedSurface(delegate: TerminalSurfaceDelegate?) -> GhosttySurface {
        let surface = GhosttySurface(screen: .alwaysOn)
        surface.delegate = delegate
        return host.mount(surface)
    }

    func served(
        _ script: String, theme: TerminalTheme? = nil, delegate: TerminalSurfaceDelegate? = nil,
        restartsWhenLost: Bool = true
    ) async throws -> (GhosttySurface, TerminalGrid) {
        let server = terminalServer()
        let surface = mountedSurface(delegate: delegate)
        server.start(
            surface,
            TerminalSurfaceConfig(
                command: "/bin/sh", args: ["-c", script], workingDirectory: root.scratch, theme: theme,
                restartsWhenLost: restartsWhenLost),
            labels: ["owner": tag])
        await waitUntil("the surface to start", timeout: Self.serverTimeout) { surface.surfacePtr != nil }
        let grid = surface.grid
        return (surface, try #require(grid))
    }

    func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    func awaitLine(
        _ grid: TerminalGrid, sourceLocation: SourceLocation = #_sourceLocation, _ match: @escaping (String) -> Bool
    ) async -> String? {
        var found: String?
        await waitUntil("a matching line on screen", timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }
}

extension ScreenWatch {
    // Awake and unlocked, whatever this Mac's own screen is.
    static var alwaysOn: ScreenWatch { ScreenWatch(isAsleep: false, isLocked: false, power: NotificationCenter()) }
}
