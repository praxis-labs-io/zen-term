import AppKit
import XCTest
import ZenTermTestSupport

@testable import TerminalKit

// Holds ShellIntegrationLaunch to the argv and environment libghostty gives a stand-in for each shell.
final class ShellIntegrationParityTests: XCTestCase {
    // Set by login(1), the stand-in, the surface, or zen-server's own terminal identity.
    private static let notIntegration: Set<String> = [
        "GHOSTTY_SURFACE_ID", "PATH", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "SHLVL", "_",
        "PWD", "OLDPWD", "HOME", "SHELL", "USER", "LOGNAME", "__CF_USER_TEXT_ENCODING", "PARITY_OUT",
    ]

    private var folder: URL!
    private let remote = MachineFacts(
        home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: "/home/deploy/ghostty")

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

    private func startInSurface(_ shell: String, _ arguments: [String]) throws -> Started {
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
                environment: ["PARITY_OUT": out]))
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        waitUntil(FileManager.default.fileExists(atPath: out + ".env"), "\(shell) to start", timeout: 20)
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
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let inherited = ProcessInfo.processInfo.environment
        let started = try startInSurface(shell, arguments)
        let path = folder.appendingPathComponent(shell).path
        let built = ShellIntegrationLaunch(
            argv: [path] + arguments, on: .thisMac(reported: nil), thisMac: inherited)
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

    func test_aShellOnThisMacFindsTheAppsBinariesOnItsPath() throws {
        let bin = try XCTUnwrap(ShellIntegrationLaunch.executableDirectory)
        let launch = ShellIntegrationLaunch(
            argv: ["/bin/zsh", "-l"], on: .thisMac(reported: nil), thisMac: ["PATH": "/usr/bin:/bin"])

        XCTAssertEqual(launch.environment["GHOSTTY_BIN_DIR"], bin)
        XCTAssertEqual(launch.environment["PATH"], "/usr/bin:/bin:" + bin)
    }

    func test_aShellOnAnotherMachineGetsNoPathAndNoAppBinaries() {
        let launch = ShellIntegrationLaunch(argv: ["/usr/bin/zsh", "-l"], on: remote, thisMac: nil)

        XCTAssertNil(launch.environment["PATH"])
        XCTAssertNil(launch.environment["GHOSTTY_BIN_DIR"])
        XCTAssertEqual(launch.environment["ZDOTDIR"], "/home/deploy/ghostty/shell-integration/zsh")
        XCTAssertEqual(launch.environment["TERMINFO"], "/home/deploy/terminfo")
    }

    func test_applesBashRunsUnchanged() {
        let launch = ShellIntegrationLaunch(argv: ["/bin/bash", "-l"], on: remote, thisMac: nil)
        XCTAssertNil(launch.shell)
        XCTAssertEqual(launch.argv, ["/bin/bash", "-l"])
        XCTAssertNil(launch.environment["ENV"])
        XCTAssertEqual(launch.environment["TERM"], "xterm-ghostty")
    }

    func test_bashKeepsItsHistoryInTheMachinesHome() {
        let launch = ShellIntegrationLaunch(argv: ["/usr/bin/bash", "-l"], on: remote, thisMac: nil)

        XCTAssertEqual(launch.shell, .bash)
        XCTAssertEqual(launch.environment["HISTFILE"], "/home/deploy/.bash_history")
        XCTAssertEqual(launch.environment["ENV"], "/home/deploy/ghostty/shell-integration/bash/ghostty.bash")
    }

    func test_thisMacsOwnValuesAreKept() throws {
        let r = try XCTUnwrap(TerminalKitResources.ghosttyResourcesPath)
        let mac = MachineFacts(home: "/Users/nobody", shell: nil, integration: r)
        let inherited = [
            "ZDOTDIR": "/z", "ENV": "/e", "XDG_DATA_DIRS": "/d", "MANPATH": "/m", "HISTFILE": "/h",
        ]
        let zsh = ShellIntegrationLaunch(argv: ["zsh"], on: mac, thisMac: inherited)
        XCTAssertEqual(zsh.environment["GHOSTTY_ZSH_ZDOTDIR"], "/z")
        XCTAssertEqual(zsh.environment["MANPATH"], "/m:\(r)/../man")
        let bash = ShellIntegrationLaunch(argv: ["bash"], on: mac, thisMac: inherited)
        XCTAssertEqual(bash.environment["GHOSTTY_BASH_ENV"], "/e")
        XCTAssertNil(bash.environment["HISTFILE"])
        let fish = ShellIntegrationLaunch(argv: ["fish"], on: mac, thisMac: inherited)
        XCTAssertEqual(fish.environment["XDG_DATA_DIRS"], "\(r)/shell-integration:/d:\(r)/..")
    }

    func test_aMissingIntegrationOnThisMacRunsTheShellUnchanged() {
        let missing = MachineFacts(home: "/Users/nobody", shell: nil, integration: "/missing/ghostty")
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(argv: argv, on: missing, thisMac: ["ZDOTDIR": "/z"])
            XCTAssertNil(launch.shell, "\(argv)")
            XCTAssertEqual(launch.argv, argv)
            XCTAssertNil(launch.environment["ZDOTDIR"])
            XCTAssertNil(launch.environment["ENV"])
            XCTAssertNil(launch.environment["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"])
            XCTAssertEqual(launch.environment["TERM"], "xterm-ghostty")
        }
    }

    func test_anotherMachinesDataAndManualFoldersAreExtendedFromTheirDefaults() {
        let fish = ShellIntegrationLaunch(argv: ["fish"], on: remote, thisMac: nil)

        XCTAssertEqual(
            fish.environment["XDG_DATA_DIRS"],
            "/home/deploy/ghostty/shell-integration:/usr/local/share:/usr/share:/home/deploy/ghostty/..")
        XCTAssertEqual(fish.environment["MANPATH"], ":/home/deploy/ghostty/../man")
    }

    func test_aMachineWithNoIntegrationRunsTheShellPlain() {
        var plain = remote
        plain.integration = nil
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(argv: argv, on: plain, thisMac: nil)
            XCTAssertNil(launch.shell, "\(argv)")
            XCTAssertEqual(launch.argv, argv)
            XCTAssertEqual(launch.environment, [:], "\(argv)")
        }
    }

    func test_anUnknownShellGetsOnlyTheTerminalEnvironment() throws {
        try assertParity("sh", ["-l"], expecting: nil)
    }
}
