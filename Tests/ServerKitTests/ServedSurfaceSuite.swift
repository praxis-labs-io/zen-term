import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A suite's surfaces in a real window, showing terminals of its test's `.testServer` root and closed with the suite.
@MainActor
class ServedSurfaceSuite {
    static let serverTimeout = TestServerRoot.answerTimeout
    nonisolated static let prerequisites = ConditionTrait.enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)
            && TerminalKitResources.ghosttyResourcesPath != nil,
        "build ZenTerm Server with bin/build-zenterm-server and stage the ghostty resources to run the server tests")

    let root: TestServerRoot
    let connection: ServerConnection
    let tag = UUID().uuidString.prefix(6).lowercased()
    var server: TerminalServer?
    var surfaces: [GhosttySurface] = []
    var attachments: [ServerAttachment] = []
    private(set) var window: NSWindow?

    init() async throws {
        root = try #require(TestServerRoot.current, "the suite needs the .testServer trait")
        connection = root.connection()
        try await connection.connect()
    }

    // The trait's `root.end()` closes the connection and servers, whenever this runs.
    isolated deinit {
        server?.detachAll()
        for attachment in attachments { attachment.detach() }
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        window?.close()
    }

    func endServer() {
        connection.close()
        root.end()
    }

    func loseProgram(of address: String) async throws {
        kill(try await root.holderPID(), SIGKILL)
        await waitUntil("\(address) to lose its program", timeout: Self.serverTimeout) {
            (try? self.root.terminalsFile().contains("holder_lost")) == true
        }
    }

    func terminalServer() -> TerminalServer {
        let server = root.terminalServer()
        self.server = server
        return server
    }

    func mountedSurface(delegate: TerminalSurfaceDelegate?) -> GhosttySurface {
        let window = window ?? openWindow()
        let surface = GhosttySurface()
        surface.delegate = delegate
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        return surface
    }

    func dispose(_ surface: GhosttySurface) {
        surface.view.removeFromSuperview()
        surface.terminate()
        surfaces.removeAll { $0 === surface }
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
        return (surface, try #require(surface.grid))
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

    private func openWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        self.window = window
        return window
    }
}
