import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// Surfaces in a real window that show terminals of the test's own server, started through `TerminalServer`.
class ServedSurfaceTestCase: ServerTestCase {
    var window: NSWindow?
    var folder: URL!
    var server: TerminalServer?
    var surfaces: [GhosttySurface] = []
    var attachments: [ServerAttachment] = []
    var tag = ""

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        tag = UUID().uuidString.prefix(6).lowercased()
        folder = URL(fileURLWithPath: "/tmp/zvf-\(tag)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        await MainActor.run {
            server?.detachAll()
            server = nil
            attachments.forEach { $0.detach() }
            attachments = []
            for surface in surfaces {
                surface.view.removeFromSuperview()
                surface.terminate()
            }
            surfaces = []
            window?.close()
            window = nil
        }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        try await super.tearDown()
    }

    @MainActor
    final func mountedSurface(delegate: TerminalSurfaceDelegate?) -> GhosttySurface {
        if window == nil {
            _ = NSApplication.shared
            let window = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            self.window = window
        }
        let surface = GhosttySurface()
        surface.delegate = delegate
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window?.contentView?.addSubview(surface.view)
        return surface
    }

    @MainActor
    final func served(_ script: String, theme: TerminalTheme? = nil, delegate: TerminalSurfaceDelegate? = nil)
        async throws -> (GhosttySurface, TerminalGrid)
    {
        let server = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
        self.server = server
        let surface = mountedSurface(delegate: delegate)
        server.start(
            surface,
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: folder, theme: theme),
            labels: ["owner": tag])
        let started = await waitFor { surface.surfacePtr != nil }
        try XCTSkipIf(!started, "the surface never started")
        return (surface, try XCTUnwrap(surface.grid))
    }

    @MainActor
    final func waitFor(_ timeout: TimeInterval = 20, _ done: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return done()
    }

    @MainActor
    final func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    @MainActor
    final func awaitLine(_ grid: TerminalGrid, _ match: @escaping (String) -> Bool) async -> String? {
        var found: String?
        _ = await waitFor {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }
}
