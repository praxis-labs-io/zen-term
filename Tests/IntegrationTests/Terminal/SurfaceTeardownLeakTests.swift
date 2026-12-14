import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class SurfaceTeardownLeakTests: SurfaceHostSuite {
    private static let markerTimeout = Duration.seconds(15)
    private static let drainTimeout: TimeInterval = 15

    private var markers: [String] = []

    // Kills only a pid that still matches its marker, so a pid the kernel reused since is left alone.
    isolated deinit {
        for marker in markers {
            for pid in (try? Self.pids(matching: marker)) ?? [] { kill(pid, SIGKILL) }
        }
    }

    @Test func childInItsOwnProcessGroupDoesNotSurviveTeardown() async throws {
        let sibling = try startSurface(script: "exec /bin/sleep 943")
        let siblingPIDs = try await spawned(matching: "^/bin/sleep 943$")
        let script = "/usr/bin/perl -e 'if (fork==0) { setpgrp(0,0); exec \"/bin/sleep 942\" } sleep 999'"
        let surface = try startSurface(script: script)
        let marker = "^/bin/sleep 942$"
        let pids = try await spawned(matching: marker)

        await teardownAndDrain(surface)

        #expect(survivors(of: pids).isEmpty, "\(marker) survived teardown")
        #expect(survivors(of: siblingPIDs) == siblingPIDs, "tearing down one surface killed a sibling's program")

        await teardownAndDrain(sibling)
        #expect(survivors(of: siblingPIDs).isEmpty)
    }

    private func startSurface(script: String) throws -> GhosttySurface {
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/zsh", args: ["-l", "-i", "-c", script]))
        try requireStarted(surface)
        return surface
    }

    private func spawned(
        matching marker: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> [pid_t] {
        var found: [pid_t] = []
        await waitUntil("\(marker) to spawn", timeout: Self.markerTimeout, sourceLocation: sourceLocation) {
            found = try Self.pids(matching: marker)
            return !found.isEmpty
        }
        markers.append(marker)
        try #require(
            !found.isEmpty, "\(ShellSession.leaderChildren().count) shell leader(s) alive at the deadline",
            sourceLocation: sourceLocation)
        return found
    }

    private func teardownAndDrain(_ surface: GhosttySurface) async {
        dispose(surface)
        await withCheckedContinuation { swept in
            ShellSessionReaper.shared.drain(timeout: Self.drainTimeout) { swept.resume() }
        }
    }

    private func survivors(of pids: [pid_t]) -> [pid_t] {
        pids.filter { kill($0, 0) == 0 || errno == EPERM }
    }

    private static func pids(matching marker: String) throws -> [pid_t] {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-f", marker]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        try pgrep.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        pgrep.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
    }
}
