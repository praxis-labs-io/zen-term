import AppKit
import ControlProtocol
import ServerKit
import Testing
import ZenTermCore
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
        _ command: String, closesOnExit: Bool
    ) -> TerminalSurfaceConfig {
        var launch = ShellLaunch.program(command, cwd: scratch, env: [:])
        let argv = PaneLaunchScript.argv(
            running: command, in: ShellMachine.thisMac.shellArgv, closesOnExit: closesOnExit, marksExit: !closesOnExit)
        launch.command = argv[0]
        launch.args = Array(argv.dropFirst())
        return launch
    }

    private func launch(
        _ command: String, in shell: String, exitClosesPane: Bool = true
    ) throws -> (surface: GhosttySurface, recorder: Recorder) {
        useShell(shell)
        let recorder = Recorder()
        let surface = hold(GhosttySurface())
        surface.delegate = recorder
        surface.view.frame = Self.surfaceFrame
        surface.start(runLaunch(command, closesOnExit: exitClosesPane))
        try requireStarted(surface)
        return (surface, recorder)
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

    private static func finished(_ event: String) -> Bool { event.hasPrefix("finished") }

    private static func atShell(_ surface: GhosttySurface) -> Bool {
        surface.foreground?.atShell ?? false
    }

    private static func foregroundProgram(of surface: GhosttySurface) -> String? {
        surface.foreground?.argv.first.flatMap(programName(argument:))
    }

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

    @Test func theShellWritesTheExitMarkOnce() throws {
        #expect(try exitMarks(running: "false", in: "/bin/bash") == ["1"])
        #expect(try exitMarks(running: "exit 3", in: "/bin/bash") == ["3"])
    }

    @Test func interruptingTheForegroundGroupEndsTheLaunchedCommandWithItsCode() async throws {
        let (surface, recorder) = try launch("sleep 100", in: "/bin/bash")
        await waitUntil("sleep in the foreground", timeout: Self.programTimeout) {
            Self.foregroundProgram(of: surface) == "sleep"
        }
        let foreground = surface.foreground?.pid
        let group = try #require(foreground)
        try #require(group != getpgrp())

        var sent: Bool?
        surface.interrupt { sent = $0 }

        #expect(sent == true)
        await waitUntil("the interrupted program's exit and status", timeout: Self.programTimeout) {
            recorder.events.sorted() == ["exited", "finished 130"]
        }
    }

    @Test func aKeptPaneReportsItsCommandsCodeOnceAndStaysOpen() async throws {
        #expect(try await events(keeping: "false", in: "/bin/zsh") == ["finished 1"])
    }
}
