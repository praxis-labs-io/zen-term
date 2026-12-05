import AppKit
import XCTest

@testable import TerminalKit

// Holds ShellIntegrationLaunch to the argv and environment libghostty gives a stand-in for each shell.
final class ShellIntegrationParityTests: XCTestCase {
    // Set by login(1), the stand-in, the surface, or zen-server's own terminal identity.
    private static let notIntegration: Set<String> = [
        "GHOSTTY_SURFACE_ID", "PATH", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "SHLVL", "_",
        "PWD", "OLDPWD", "HOME", "SHELL", "USER", "LOGNAME", "__CF_USER_TEXT_ENCODING", "PARITY_OUT",
    ]

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = NSApplication.shared
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("zsip-\(UUID().uuidString.prefix(6))")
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

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        super.tearDown()
    }

    private struct Started {
        var arguments: [String]
        var environment: [String: String]
    }

    private func startInSurface(_ shell: String, _ arguments: [String], term: String? = nil) throws -> Started {
        let out = folder.appendingPathComponent("out-\(UUID().uuidString.prefix(6))").path
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let surface = GhosttySurface()
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.start(
            TerminalSurfaceConfig(
                command: folder.appendingPathComponent(shell).path, args: arguments,
                environment: ["PARITY_OUT": out], term: term))
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !FileManager.default.fileExists(atPath: out + ".env") {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let argv = try XCTUnwrap(FileManager.default.contents(atPath: out + ".argv"), "\(shell) never started")
        let env = try XCTUnwrap(FileManager.default.contents(atPath: out + ".env"))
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

    private func assertParity(
        _ shell: String, _ arguments: [String], expecting expected: ShellIntegrationLaunch.Shell?,
        term: String = ShellIntegrationLaunch.defaultTerm,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let inherited = ProcessInfo.processInfo.environment
        let surfaced = term == ShellIntegrationLaunch.defaultTerm ? nil : term
        let started = try startInSurface(shell, arguments, term: surfaced)
        let path = folder.appendingPathComponent(shell).path
        let built = ShellIntegrationLaunch(argv: [path] + arguments, inherited: inherited, term: term)
        let label = "\(shell) \(arguments)"

        XCTAssertEqual(built.shell, expected, label, file: file, line: line)
        XCTAssertEqual(built.argv, [path] + started.arguments, "argv for \(label)", file: file, line: line)
        let integration = started.environment.filter { key, value in
            !Self.notIntegration.contains(key) && inherited[key] != value
        }
        for key in Set(integration.keys).union(built.environment.keys).sorted() {
            XCTAssertEqual(
                built.environment[key], started.environment[key], "\(key) for \(label)", file: file, line: line)
        }
    }

    func test_zsh() throws {
        try assertParity("zsh", ["-l", "-i"], expecting: .zsh)
    }

    func test_bash() throws {
        try assertParity("bash", ["--norc", "--rcfile", "/parity/rc", "-i"], expecting: .bash)
        try assertParity("bash", ["-l", "--", "--posix"], expecting: .bash)
    }

    func test_bashWithACommandOrPosixRunsUnchanged() throws {
        try assertParity("bash", ["-lc", "true"], expecting: nil)
        try assertParity("bash", ["--posix"], expecting: nil)
    }

    func test_fish() throws {
        try assertParity("fish", ["-l"], expecting: .fish)
    }

    func test_elvish() throws {
        try assertParity("elvish", [], expecting: .elvish)
    }

    func test_nushell() throws {
        try assertParity("nu", ["-l"], expecting: .nushell)
    }

    func test_nushellWithACommandKeepsTheDataDirectoryButRunsUnchanged() throws {
        try assertParity("nu", ["--command", "true"], expecting: nil)
    }

    func test_aServerShellFindsTheAppsBinariesOnItsPath() throws {
        let bin = try XCTUnwrap(ShellIntegrationLaunch.executableDirectory)
        let launch = ShellIntegrationLaunch(argv: ["/bin/zsh", "-l"], inherited: ["PATH": "/usr/bin:/bin"])

        XCTAssertEqual(launch.environment["GHOSTTY_BIN_DIR"], bin)
        XCTAssertEqual(launch.environment["PATH"], "/usr/bin:/bin:" + bin)
    }

    func test_applesBashRunsUnchanged() {
        let launch = ShellIntegrationLaunch(argv: ["/bin/bash", "-l"], inherited: [:], resources: "/r/ghostty")
        XCTAssertNil(launch.shell)
        XCTAssertEqual(launch.argv, ["/bin/bash", "-l"])
        XCTAssertNil(launch.environment["ENV"])
        XCTAssertEqual(launch.environment["TERM"], "xterm-ghostty")
        XCTAssertEqual(launch.environment["TERMINFO"], "/r/terminfo")
        XCTAssertNil(launch.environment["TERMINFO_DIRS"])
    }

    func test_theValuesItReplacesAreKept() throws {
        let r = try XCTUnwrap(TerminalKitResources.ghosttyResourcesPath)
        let inherited = [
            "ZDOTDIR": "/z", "ENV": "/e", "XDG_DATA_DIRS": "/d", "MANPATH": "/m", "HISTFILE": "/h",
        ]
        let zsh = ShellIntegrationLaunch(argv: ["zsh"], inherited: inherited, resources: r)
        XCTAssertEqual(zsh.environment["GHOSTTY_ZSH_ZDOTDIR"], "/z")
        XCTAssertEqual(zsh.environment["MANPATH"], "/m:\(r)/../man")
        let bash = ShellIntegrationLaunch(argv: ["bash"], inherited: inherited, resources: r)
        XCTAssertEqual(bash.environment["GHOSTTY_BASH_ENV"], "/e")
        XCTAssertNil(bash.environment["HISTFILE"])
        let fish = ShellIntegrationLaunch(argv: ["fish"], inherited: inherited, resources: r)
        XCTAssertEqual(fish.environment["XDG_DATA_DIRS"], "\(r)/shell-integration:/d:\(r)/..")
    }

    func test_aMissingIntegrationRunsTheShellUnchanged() {
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(argv: argv, inherited: ["ZDOTDIR": "/z"], resources: "/missing/ghostty")
            XCTAssertNil(launch.shell, "\(argv)")
            XCTAssertEqual(launch.argv, argv)
            XCTAssertNil(launch.environment["ZDOTDIR"])
            XCTAssertNil(launch.environment["ENV"])
            XCTAssertNil(launch.environment["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"])
            XCTAssertEqual(launch.environment["TERM"], "xterm-ghostty")
        }
    }

    func test_anUnknownShellGetsOnlyTheTerminalEnvironment() throws {
        try assertParity("sh", ["-l"], expecting: nil)
    }

    func test_aCustomTermMatchesTheSurfaceAndAddsTheSystemTerminfo() throws {
        try assertParity("sh", ["-l"], expecting: nil, term: "xterm-256color")
        let launch = ShellIntegrationLaunch(
            argv: ["/bin/sh", "-l"], inherited: ["TERMINFO_DIRS": "/custom"], resources: "/r/ghostty",
            term: "xterm-256color")
        XCTAssertEqual(launch.environment["TERM"], "xterm-256color")
        XCTAssertEqual(launch.environment["TERMINFO"], "/usr/share/terminfo")
        XCTAssertEqual(launch.environment["TERMINFO_DIRS"], "/custom:/usr/share/terminfo")
        let listed = ShellIntegrationLaunch(
            argv: ["/bin/sh"], inherited: ["TERMINFO_DIRS": "/usr/share/terminfo:/custom"],
            resources: "/r/ghostty", term: "xterm-256color")
        XCTAssertEqual(listed.environment["TERMINFO_DIRS"], "/usr/share/terminfo:/custom")
    }

    func test_applyingTermFollowsAWorkspaceTermAndKeepsItsTerminfo() {
        let ghostty = ShellIntegrationLaunch.applyingTerm(
            "xterm-256color", to: ["TERM": "xterm-ghostty"], inherited: [:], resources: "/r/ghostty")
        XCTAssertEqual(ghostty["TERM"], "xterm-ghostty")
        XCTAssertEqual(ghostty["TERMINFO"], "/r/terminfo")
        XCTAssertNil(ghostty["TERMINFO_DIRS"])

        let screen = ShellIntegrationLaunch.applyingTerm(
            "xterm-ghostty", to: ["TERM": "screen", "TERMINFO": "/custom"], inherited: [:],
            resources: "/r/ghostty")
        XCTAssertEqual(screen["TERM"], "screen")
        XCTAssertEqual(screen["TERMINFO"], "/custom")
        XCTAssertEqual(screen["TERMINFO_DIRS"], "/usr/share/terminfo")
    }

    func test_xterm256colorResolvesOnceTerminfoIsNotTheBundledDatabase() throws {
        let out = folder.appendingPathComponent("infocmp-\(UUID().uuidString.prefix(6))").path
        let script = folder.appendingPathComponent("infocmp.sh")
        try """
        #!/bin/sh
        printf '%s\\n' "$TERM" > '\(out)'
        if /usr/bin/infocmp -x xterm-256color >/dev/null 2>&1; then
          echo ok >> '\(out)'
        else
          echo missing >> '\(out)'
        fi
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let surface = GhosttySurface()
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.start(TerminalSurfaceConfig(command: script.path, term: "xterm-256color"))
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let deadline = Date().addingTimeInterval(20)
        var text = ""
        while Date() < deadline, !text.contains("ok"), !text.contains("missing") {
            text = String(decoding: FileManager.default.contents(atPath: out) ?? Data(), as: UTF8.self)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(text.hasPrefix("xterm-256color\n"), text)
        XCTAssertTrue(text.contains("ok"), "ncurses did not resolve xterm-256color: \(text)")
    }
}
