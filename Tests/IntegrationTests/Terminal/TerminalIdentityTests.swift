import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// Claude sends the progress reports behind an agent's state only to a terminal that says it is ghostty 1.2.0 or later.
@MainActor
@Suite(.serialized, .leakChecked)
final class TerminalIdentityTests: SurfaceHostSuite {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var titles: [String] = []

        func surface(_ s: TerminalSurface, titleDidChange title: String) {
            titles.append(title)
        }
    }

    @Test func theVersion_isOneClaudeReportsProgressTo() throws {
        let version = try #require(TerminalIdentity.environment["TERM_PROGRAM_VERSION"])
        let core = version.split(separator: "-").first.map(String.init) ?? ""
        let parts = core.split(separator: ".").compactMap { Int($0) }

        #expect(TerminalIdentity.environment["TERM_PROGRAM"] == "ghostty")
        #expect(parts.count == 3, "\(version) is not a semantic version")
        #expect(!parts.lexicographicallyPrecedes([1, 2, 0]), "Claude sends progress only from ghostty 1.2.0 on")
    }

    @Test func theIdentity_isWhatALocalChildSees() async throws {
        let recorder = Recorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        surface.start(
            TerminalSurfaceConfig(
                command: "/bin/sh",
                args: [
                    "-c",
                    #"printf '\033]0;%s|%s|%s\007' "$COLORTERM" "$TERM_PROGRAM" "$TERM_PROGRAM_VERSION"; sleep 100"#,
                ]))
        try requireStarted(surface)

        await waitUntil("the child's report", timeout: .seconds(30)) { recorder.titles.contains { $0.contains("|") } }

        let colors = try #require(TerminalIdentity.environment["COLORTERM"])
        let program = try #require(TerminalIdentity.environment["TERM_PROGRAM"])
        let version = try #require(TerminalIdentity.environment["TERM_PROGRAM_VERSION"])
        #expect(!version.isEmpty)
        #expect(recorder.titles.last { $0.contains("|") } == "\(colors)|\(program)|\(version)")
    }
}
