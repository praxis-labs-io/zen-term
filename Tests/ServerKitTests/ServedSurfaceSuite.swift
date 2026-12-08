import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A suite's surfaces in a real window, showing terminals of its test's `.testServer` root and closed with the suite.
@MainActor
class ServedSurfaceSuite {
    // A hang guard for a wait on the test's own server, which a loaded CI machine answers slowly.
    static let serverTimeout: Duration = .seconds(20)
    nonisolated static let canRun =
        FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)
        && TerminalKitResources.ghosttyResourcesPath != nil

    let root: TestServerRoot
    let connection: ServerConnection
    let tag = UUID().uuidString.prefix(6).lowercased()
    var server: TerminalServer?
    var surfaces: [GhosttySurface] = []
    var attachments: [ServerAttachment] = []
    private(set) var window: NSWindow?

    init() async throws {
        root = try #require(TestServerRoot.current, "the suite needs the .testServer trait")
        connection = ServerConnection(endpoint: root.endpoint)
        try await connection.connect()
    }

    isolated deinit {
        connection.close()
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

    func setShell(_ shell: String) throws {
        let folder = root.url.appendingPathComponent("c/zenterm-server")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("shell = \(shell)\n".utf8).write(to: folder.appendingPathComponent("config.toml"))
    }

    func loseProgram(of address: String) async throws {
        kill(try await root.holderPID(), SIGKILL)
        await waitUntil("\(address) to lose its program", timeout: Self.serverTimeout) {
            (try? self.terminalsFile().contains("holder_lost")) == true
        }
    }

    func terminalsFile() throws -> String {
        let sessions = root.url.appendingPathComponent("s/zenterm-server")
        let session = try #require(try FileManager.default.contentsOfDirectory(atPath: sessions.path).first)
        return try String(
            contentsOf: sessions.appendingPathComponent(session).appendingPathComponent("terminals.json"),
            encoding: .utf8)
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
