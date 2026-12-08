import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// Holds ShellIntegrationLaunch to the argv and environment libghostty gives a stand-in for each shell.
@MainActor
@Suite(
    .leakChecked,
    .serialized,
    .enabled(if: TerminalKitResources.ghosttyResourcesPath != nil, "stage the ghostty resources to run these tests"))
final class ShellIntegrationParityTests: SurfaceHostSuite {
    // Set by login(1), the stand-in, the surface, or zen-server's own terminal identity.
    private static let notIntegration: Set<String> = [
        "GHOSTTY_SURFACE_ID", "PATH", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "SHLVL", "_",
        "PWD", "OLDPWD", "HOME", "SHELL", "USER", "LOGNAME", "__CF_USER_TEXT_ENCODING", "PARITY_OUT",
    ]

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "zsip-\(UUID().uuidString.prefix(6))")

    init() throws {
        super.init()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let standIn = """
            #!/bin/sh
            for arg in "$@"; do printf '%s\\0' "$arg"; done > "$PARITY_OUT.argv.tmp"
            env -0 > "$PARITY_OUT.env.tmp"
            mv "$PARITY_OUT.argv.tmp" "$PARITY_OUT.argv"
            mv "$PARITY_OUT.env.tmp" "$PARITY_OUT.env"
            exec sleep 100
            """
        for name in ["zsh", "bash", "fish", "elvish", "nu", "sh"] {
            let path = folder.appendingPathComponent(name).path
            try standIn.write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
    }

    isolated deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private struct Started {
        var arguments: [String]
        var environment: [String: String]
    }

    private func startInSurface(_ shell: String, _ arguments: [String]) async throws -> Started {
        let out = folder.appendingPathComponent("out-\(UUID().uuidString.prefix(6))").path
        let surface = mount(GhosttySurface())
        defer { dispose(surface) }
        surface.start(
            TerminalSurfaceConfig(
                command: folder.appendingPathComponent(shell).path, args: arguments,
                environment: ["PARITY_OUT": out]))
        try requireStarted(surface)
        await waitUntil("\(shell) to start", timeout: .seconds(20)) {
            FileManager.default.fileExists(atPath: out + ".env")
        }
        let argv = try #require(FileManager.default.contents(atPath: out + ".argv"), "\(shell) never started")
        let env = try #require(FileManager.default.contents(atPath: out + ".env"))
        let pairs = Self.fields(env).compactMap { entry -> (String, String)? in
            guard let equals = entry.firstIndex(of: "=") else { return nil }
            return (String(entry[..<equals]), String(entry[entry.index(after: equals)...]))
        }
        return Started(arguments: Self.fields(argv), environment: Dictionary(pairs) { $1 })
    }

    private static func fields(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: false).dropLast().map {
            String(decoding: $0, as: UTF8.self)
        }
    }

    private func expectParity(
        _ shell: String, _ arguments: [String], expecting expected: ShellIntegrationLaunch.Shell?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let inherited = ProcessInfo.processInfo.environment
        let started = try await startInSurface(shell, arguments)
        let path = folder.appendingPathComponent(shell).path
        let built = ShellIntegrationLaunch(argv: [path] + arguments, inherited: inherited)
        let label = "\(shell) \(arguments)"

        #expect(built.shell == expected, "\(label)", sourceLocation: sourceLocation)
        #expect(built.argv == [path] + started.arguments, "argv for \(label)", sourceLocation: sourceLocation)
        let integration = started.environment.filter { key, value in
            !Self.notIntegration.contains(key) && inherited[key] != value
        }
        for key in Set(integration.keys).union(built.environment.keys).sorted() {
            #expect(
                built.environment[key] == started.environment[key], "\(key) for \(label)",
                sourceLocation: sourceLocation)
        }
    }

    @Test func zsh() async throws {
        try await expectParity("zsh", ["-l", "-i"], expecting: .zsh)
    }

    @Test func bash() async throws {
        try await expectParity("bash", ["--norc", "--rcfile", "/parity/rc", "-i"], expecting: .bash)
        try await expectParity("bash", ["-l", "--", "--posix"], expecting: .bash)
    }

    @Test func bashWithACommandOrPosixRunsUnchanged() async throws {
        try await expectParity("bash", ["-lc", "true"], expecting: nil)
        try await expectParity("bash", ["--posix"], expecting: nil)
    }

    @Test func fish() async throws {
        try await expectParity("fish", ["-l"], expecting: .fish)
    }

    @Test func elvish() async throws {
        try await expectParity("elvish", [], expecting: .elvish)
    }

    @Test func nushell() async throws {
        try await expectParity("nu", ["-l"], expecting: .nushell)
    }

    @Test func nushellWithACommandKeepsTheDataDirectoryButRunsUnchanged() async throws {
        try await expectParity("nu", ["--command", "true"], expecting: nil)
    }

    @Test func aServerShellFindsTheAppsBinariesOnItsPath() throws {
        let bin = try #require(ShellIntegrationLaunch.executableDirectory)
        let launch = ShellIntegrationLaunch(argv: ["/bin/zsh", "-l"], inherited: ["PATH": "/usr/bin:/bin"])

        #expect(launch.environment["GHOSTTY_BIN_DIR"] == bin)
        #expect(launch.environment["PATH"] == "/usr/bin:/bin:" + bin)
    }

    @Test func applesBashRunsUnchanged() {
        let launch = ShellIntegrationLaunch(argv: ["/bin/bash", "-l"], inherited: [:], resources: "/r/ghostty")
        #expect(launch.shell == nil)
        #expect(launch.argv == ["/bin/bash", "-l"])
        #expect(launch.environment["ENV"] == nil)
        #expect(launch.environment["TERM"] == "xterm-ghostty")
    }

    @Test func theValuesItReplacesAreKept() throws {
        let r = try #require(TerminalKitResources.ghosttyResourcesPath)
        let inherited = [
            "ZDOTDIR": "/z", "ENV": "/e", "XDG_DATA_DIRS": "/d", "MANPATH": "/m", "HISTFILE": "/h",
        ]
        let zsh = ShellIntegrationLaunch(argv: ["zsh"], inherited: inherited, resources: r)
        #expect(zsh.environment["GHOSTTY_ZSH_ZDOTDIR"] == "/z")
        #expect(zsh.environment["MANPATH"] == "/m:\(r)/../man")
        let bash = ShellIntegrationLaunch(argv: ["bash"], inherited: inherited, resources: r)
        #expect(bash.environment["GHOSTTY_BASH_ENV"] == "/e")
        #expect(bash.environment["HISTFILE"] == nil)
        let fish = ShellIntegrationLaunch(argv: ["fish"], inherited: inherited, resources: r)
        #expect(fish.environment["XDG_DATA_DIRS"] == "\(r)/shell-integration:/d:\(r)/..")
    }

    @Test func aMissingIntegrationRunsTheShellUnchanged() {
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(argv: argv, inherited: ["ZDOTDIR": "/z"], resources: "/missing/ghostty")
            #expect(launch.shell == nil, "\(argv)")
            #expect(launch.argv == argv)
            #expect(launch.environment["ZDOTDIR"] == nil)
            #expect(launch.environment["ENV"] == nil)
            #expect(launch.environment["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] == nil)
            #expect(launch.environment["TERM"] == "xterm-ghostty")
        }
    }

    @Test func anUnknownShellGetsOnlyTheTerminalEnvironment() async throws {
        try await expectParity("sh", ["-l"], expecting: nil)
    }
}
