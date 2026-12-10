import AppKit
import ControlProtocol
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

// A launched program runs under the user's shell, which reports its exit code and must leave it the pane's foreground.
@MainActor
@Suite(.serialized, .leakChecked)
final class LaunchedProgramShellTests: SurfaceHostSuite {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var events: [String] = []

        func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
            events.append("finished \(result.exitCode.map(String.init) ?? "nil")")
        }

        func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { events.append("exited") }
    }

    private static let programTimeout = Duration.seconds(30)

    private let originalConfig = GeneralConfig.current
    private let scratch: URL

    init() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("zen-launch-\(UUID().uuidString)")
        super.init()
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    isolated deinit {
        for surface in surfaces { dispose(surface) }
        try? FileManager.default.removeItem(at: scratch)
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private func useShell(_ shell: String) {
        var config = GeneralConfig.builtIn
        config.shell = shell
        GeneralConfig.setCurrentForTesting(config)
    }

    private func runLaunch(
        _ command: String, env: [String: String] = [:], closesOnExit: Bool
    ) -> TerminalSurfaceConfig {
        var launch = ShellLaunch.program(command, cwd: scratch, env: env)
        let argv = PaneLaunchScript.argv(
            running: command, in: ShellMachine.thisMac.shellArgv, closesOnExit: closesOnExit, marksExit: !closesOnExit)
        launch.command = argv[0]
        launch.args = Array(argv.dropFirst())
        return launch
    }

    private func launch(
        _ command: String, in shell: String, exitClosesPane: Bool = true, env: [String: String] = [:]
    ) throws -> (surface: GhosttySurface, recorder: Recorder) {
        useShell(shell)
        let recorder = Recorder()
        let surface = hold(GhosttySurface())
        surface.delegate = recorder
        surface.view.frame = Self.surfaceFrame
        surface.start(runLaunch(command, env: env, closesOnExit: exitClosesPane))
        try requireStarted(surface)
        return (surface, recorder)
    }

    private func events(running command: String, in shell: String, env: [String: String] = [:]) async throws
        -> [String]
    {
        let recorder = try launch(command, in: shell, env: env).recorder
        await waitUntil("the exit and its code", timeout: Self.programTimeout) {
            recorder.events.contains("exited") && recorder.events.contains(where: Self.finished)
        }
        return recorder.events.sorted()
    }

    private func events(keeping command: String, in shell: String) async throws -> [String] {
        let (surface, recorder) = try launch(command, in: shell, exitClosesPane: false)
        await waitUntil("the program to end", timeout: Self.programTimeout) {
            recorder.events.contains(where: Self.finished) || recorder.events.contains("exited")
        }
        await waitUntil("the shell", timeout: Self.programTimeout) {
            recorder.events.contains("exited") || Self.atShell(surface)
        }
        return recorder.events
    }

    // The shell is still the foreground group between the done mark and its own exit, so wait for the exit itself.
    private func events(keepingUntilItsShellExits command: String, in shell: String) async throws -> [String] {
        let recorder = try launch(command, in: shell, exitClosesPane: false).recorder
        await waitUntil("the shell's exit", timeout: Self.programTimeout) {
            recorder.events.contains(where: Self.finished) && recorder.events.contains("exited")
        }
        return recorder.events.sorted()
    }

    private static func finished(_ event: String) -> Bool { event.hasPrefix("finished") }

    private static func atShell(_ surface: GhosttySurface) -> Bool {
        surface.foreground?.atShell ?? false
    }

    private static func foregroundProgram(of surface: GhosttySurface) -> String? {
        surface.foreground?.argv.first.flatMap(ProcessArguments.programName(from:))
    }

    private func awaitForeground(
        _ expected: String, of surface: GhosttySurface, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil(
            "\(expected) in the foreground: \(label)", timeout: .seconds(15), sourceLocation: sourceLocation
        ) {
            Self.foregroundProgram(of: surface) == expected
        }
    }

    // An interactive shell needs a terminal, and the surface drops a repeated mark, so this reads the shell's own output.
    private func exitMarks(running command: String, in shell: String) throws -> [String] {
        useShell(shell)
        let launch = runLaunch(command, closesOnExit: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", try #require(launch.command)] + launch.args
        process.currentDirectoryURL = scratch
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let ended = DispatchSemaphore(value: 0)
        defer { ended.signal() }
        DispatchQueue.global().async {
            if ended.wait(timeout: .now() + 20) == .timedOut, process.isRunning { process.terminate() }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).components(separatedBy: "\u{1b}]133;D;").dropFirst()
            .map { String($0.prefix { $0 != "\u{07}" }) }
    }

    @Test func theShellReportsTheLaunchedProgramsExitCodeAroundItsExit() async throws {
        #expect(try await events(running: "(exit 7)", in: "/bin/zsh") == ["exited", "finished 7"])
        #expect(try await events(running: "true", in: "/bin/bash") == ["exited", "finished 0"])
    }

    @Test func aCommandEndingInTheShellsOwnExitStillReportsItsCode() async throws {
        #expect(try await events(running: "exit 3", in: "/bin/zsh") == ["exited", "finished 3"])
        #expect(try await events(running: "sleep 1; exit 5", in: "/bin/bash") == ["exited", "finished 5"])
        #expect(try await events(running: "exit 6", in: "/bin/sh") == ["exited", "finished 6"])
        #expect(try await events(running: "exit 7", in: "/bin/ksh") == ["exited", "finished 7"])
    }

    // dash shows its traps only to itself, not to a `$(trap)`, so it gets no exit hook that could replace one.
    @Test func dashReportsAnExitCodeOnlyWhenItsCommandEndsOnItsOwn() async throws {
        #expect(try await events(running: "false", in: "/bin/dash") == ["exited", "finished 1"])
        #expect(try exitMarks(running: "exit 6", in: "/bin/dash") == [])
    }

    @Test func theShellWritesTheExitMarkOnce() throws {
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh", "/bin/ksh", "/bin/dash"] {
            #expect(try exitMarks(running: "false", in: shell) == ["1"], "\(shell)")
        }
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh", "/bin/ksh"] {
            #expect(try exitMarks(running: "exit 3", in: shell) == ["3"], "\(shell)")
        }
    }

    @Test func aCommandThatSetsItsOwnExitTrapStillReportsItsCode() async throws {
        #expect(try await events(running: "trap 'echo bye' EXIT; exit 4", in: "/bin/zsh") == ["exited", "finished 4"])
        #expect(try await events(running: "trap 'echo bye' EXIT; false", in: "/bin/bash") == ["exited", "finished 1"])
    }

    @Test func anExitTrapFromTheUsersStartupFilesStillRunsWithTheExitStatus() async throws {
        for shell in ["/bin/sh", "/bin/ksh"] {
            let marker = scratch.appendingPathComponent("rc-trap-\(URL(fileURLWithPath: shell).lastPathComponent)")
            let rc = scratch.appendingPathComponent("rc.sh")
            try "trap 'echo \"it'\\''s $?\" > \"\(marker.path)\"' EXIT\n".write(
                to: rc, atomically: true, encoding: .utf8)
            #expect(
                try await events(running: "exit 3", in: shell, env: ["ENV": rc.path]) == ["exited", "finished 3"],
                "\(shell)")
            await waitUntil("the marker", timeout: Self.programTimeout) {
                FileManager.default.fileExists(atPath: marker.path)
            }
            let written = try? String(contentsOf: marker, encoding: .utf8)
            #expect(written == "it's 3\n", "\(shell)")
        }
    }

    @Test func aKeptPaneWhoseCommandEndsInTheShellsOwnExitReportsItsCode() async throws {
        #expect(try await events(keepingUntilItsShellExits: "exit 5", in: "/bin/zsh") == ["exited", "finished 5"])
        #expect(
            try await events(keepingUntilItsShellExits: "sleep 1; exit 2", in: "/bin/bash") == ["exited", "finished 2"])
    }

    @Test func aKeptPaneReportsItsCommandsCodeOnceAndStaysOpen() async throws {
        #expect(try await events(keeping: "false", in: "/bin/zsh") == ["finished 1"])
        #expect(try await events(keeping: "true", in: "/bin/bash") == ["finished 0"])
    }

    @Test func theLaunchedCommandIsThePanesForegroundProgram() async throws {
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh"] {
            for command in ["sleep 100", "sleep 100 && true"] {
                for closes in [true, false] {
                    let surface = try launch(command, in: shell, exitClosesPane: closes).surface
                    let label = "\(shell), \(command), closes \(closes)"
                    await awaitForeground("sleep", of: surface, label)
                    let atShell = Self.atShell(surface)
                    #expect(!atShell, "\(label)")
                    dispose(surface)
                }
            }
        }
    }

    @Test func aLaunchedAgentIsThePanesForegroundProgram() async throws {
        let claude = scratch.appendingPathComponent("claude")
        try FileManager.default.createSymbolicLink(at: claude, withDestinationURL: URL(fileURLWithPath: "/bin/sleep"))
        for shell in ["/bin/zsh", "/bin/bash"] {
            for closes in [true, false] {
                let surface = try launch("\(claude.path) 100", in: shell, exitClosesPane: closes).surface
                await awaitForeground("claude", of: surface, "\(shell), closes \(closes)")
                dispose(surface)
            }
        }
    }

    @Test func interruptingTheForegroundGroupEndsTheLaunchedCommandWithItsCode() async throws {
        let cases = [
            ("/bin/zsh", true, ["exited", "finished 130"]), ("/bin/bash", true, ["exited", "finished 130"]),
            ("/bin/zsh", false, ["exited", "finished 130"]), ("/bin/bash", false, ["finished 130"]),
        ]
        for (shell, closes, ended) in cases {
            let (surface, recorder) = try launch("sleep 100", in: shell, exitClosesPane: closes)
            let label = "\(shell), closes \(closes)"
            await awaitForeground("sleep", of: surface, label)
            let foreground = surface.foreground?.pid
            let group = try #require(foreground, "\(label)")
            try #require(group != getpgrp(), "a signal to the test's own group would end the test run")
            var sent: Bool?
            surface.interrupt { sent = $0 }
            #expect(sent == true, "\(label)")
            await waitUntil("the interrupted program's events: \(label)", timeout: Self.programTimeout) {
                recorder.events.sorted() == ended
            }
            await waitUntil("the shell", timeout: .seconds(5)) {
                recorder.events.contains("exited") || Self.atShell(surface)
            }
            #expect(recorder.events.sorted() == ended, "\(label)")
            dispose(surface)
        }
    }
}
