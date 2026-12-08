import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyForegroundProcessTests: SurfaceHostSuite {
    @Test func aDirectPanesForeground_isItsProgramReadFromThePty() async throws {
        let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("zen-fg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let surface = mount(GhosttySurface())
        let unstartedForeground = surface.foreground
        #expect(unstartedForeground == nil, "a surface that has not started has no foreground")
        surface.start(
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "echo $$ > '\(pidFile.path)'; exec sleep 100"]))
        try requireStarted(surface)

        var program: pid_t?
        await waitUntil("the program to start", timeout: .seconds(10)) {
            program = (try? String(contentsOf: pidFile, encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return program != nil
        }
        let pid = try #require(program, "the program never started")

        let group = getpgid(pid)
        let foreground = surface.foreground
        #expect(foreground == LocalForeground.read(group: group, passwordInput: false))
        #expect(foreground?.pid == group)
    }
}
