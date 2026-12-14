import ServerKit
import XCTest

// nu and elvish are not installed here, so a stand-in under each name records how the launch script starts it.
final class ForeignShellLaunchTests: XCTestCase {
    private var scratch: URL!
    private var resources: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("zen-foreign-\(UUID().uuidString)")
        resources = scratch.appendingPathComponent("ghostty")
        try FileManager.default.createDirectory(
            at: resources.appendingPathComponent("shell-integration"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: scratch.appendingPathComponent("bin"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
        try super.tearDownWithError()
    }

    private struct Started {
        let status: Int32
        let output: String
        let marker: String?
        let shellRecord: [String]?
    }

    private func standIn(_ name: String) throws -> String {
        let path = scratch.appendingPathComponent("bin/\(name)").path
        let record = scratch.appendingPathComponent("shell").path
        let body = """
            #!/bin/sh
            { for a in "$@"; do printf 'arg %s\\n' "$a"; done
              printf 'xdg %s\\n' "${GHOSTTY_SHELL_INTEGRATION_XDG_DIR-}"; printf 'dirs %s\\n' "${XDG_DATA_DIRS%%:*}"; } > '\(record)'

            """
        try body.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    // Only POSIX sh reads `x=ran`, `"$x"` and `>`, so the marker proves sh, not the configured shell, ran the command.
    private var command: String { "x=ran; printf '%s' \"$x\" > '\(scratch.appendingPathComponent("marker").path)'" }

    private func start(
        in shellArgv: [String], closesOnExit: Bool = false, command: String? = nil, integration: Bool = true,
        account: String? = nil
    ) throws -> Started {
        for record in ["shell", "marker"] {
            try? FileManager.default.removeItem(at: scratch.appendingPathComponent(record))
        }
        let argv = PaneLaunchScript.argv(
            running: command ?? self.command, in: shellArgv, closesOnExit: closesOnExit, marksExit: true)
        let facts = MachineFacts(home: scratch.path, shell: nil, integration: integration ? resources.path : nil)
        let launch = ShellIntegrationLaunch(argv: argv, on: facts, thisMac: nil, appBin: nil)
        var environment = ["HOME": scratch.path, "PATH": "/usr/bin:/bin"]
        environment["SHELL"] = account
        environment.merge(launch.environment) { $1 }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.argv[0])
        process.arguments = Array(launch.argv.dropFirst())
        process.environment = environment
        process.currentDirectoryURL = scratch
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let read = { (name: String) in
            try? String(contentsOf: self.scratch.appendingPathComponent(name), encoding: .utf8)
        }
        return Started(
            status: process.terminationStatus, output: String(decoding: data, as: UTF8.self), marker: read("marker"),
            shellRecord: read("shell").map {
                $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            })
    }

    private func integrated(_ args: [String]) -> [String] {
        let dir = resources.appendingPathComponent("shell-integration").path
        return args.map { "arg \($0)" } + [
            "xdg \(dir)", "dirs \(dir)", "",
        ]
    }

    func test_aKeptCommandUnderNu_runsInSh_thenStartsNuWithItsIntegration() throws {
        let nu = try standIn("nu")
        let started = try start(in: [nu, "-l", "-i"])

        XCTAssertEqual(started.marker, "ran")
        XCTAssertTrue(started.output.contains("\u{1b}]133;D;0\u{07}"), started.output)
        XCTAssertEqual(started.shellRecord, integrated(["--execute", "use ghostty *", "-l", "-i"]))
    }

    func test_aKeptCommandUnderElvish_runsInSh_thenStartsElvishWithItsIntegration() throws {
        let elvish = try standIn("elvish")
        let started = try start(in: [elvish])

        XCTAssertEqual(started.marker, "ran")
        XCTAssertEqual(started.shellRecord, integrated([]))
    }

    func test_aKeptCommandUnderRc_runsInSh_thenStartsRc() throws {
        let started = try start(in: [try standIn("rc"), "-l"])

        XCTAssertEqual(started.marker, "ran")
        XCTAssertEqual(started.shellRecord?.first, "arg -l")
    }

    func test_aKeptCommandUnderNu_onAMachineWithoutTheIntegration_startsNuPlain() throws {
        let nu = try standIn("nu")
        let started = try start(in: [nu, "-l", "-i"], integration: false)

        XCTAssertEqual(started.marker, "ran")
        XCTAssertEqual(started.shellRecord, ["arg -l", "arg -i", "xdg ", "dirs ", ""])
    }

    func test_aCommandThatClosesItsPaneUnderNu_endsWithItsStatus_andStartsNoShell() throws {
        let nu = try standIn("nu")
        let started = try start(in: [nu, "-l", "-i"], closesOnExit: true, command: "exit 3")

        XCTAssertEqual(started.status, 3)
        XCTAssertTrue(started.output.contains("\u{1b}]133;D;3\u{07}"), started.output)
        XCTAssertNil(started.shellRecord)
    }

    // Such a machine starts every shell with no integration of its own, a plain pane's shell as well.
    func test_anAccountShellOfNu_onAMachineThatReportsNoShell_runsTheCommandInSh_thenStartsNuPlain() throws {
        let nu = try standIn("nu")
        let started = try start(in: PaneLaunchScript.unreportedLoginShell, account: nu)

        XCTAssertEqual(started.marker, "ran")
        XCTAssertEqual(started.shellRecord, ["arg -l", "arg -i", "xdg ", "dirs /usr/local/share", ""])
    }

    func test_anAccountShellOfFish_onAMachineThatReportsNoShell_getsTheFishScript() throws {
        let fish = try standIn("fish")
        let started = try start(in: PaneLaunchScript.unreportedLoginShell, command: "make", account: fish)
        let args = try XCTUnwrap(started.shellRecord)

        XCTAssertEqual(Array(args.prefix(3)), ["arg -l", "arg -i", "arg -c"])
        XCTAssertTrue(args[3].contains("printf '\\033]133;D;%d\\007' $status; "), args[3])
        XCTAssertFalse(args.joined().contains("__zen_mark"), "\(args)")
    }

    func test_anAccountShellOfZshOrMksh_onAMachineThatReportsNoShell_stillGetsTheShScript() throws {
        for name in ["zsh", "mksh"] {
            let started = try start(
                in: PaneLaunchScript.unreportedLoginShell, command: "make", account: try standIn(name))
            let args = try XCTUnwrap(started.shellRecord, name)

            XCTAssertEqual(Array(args.prefix(3)), ["arg -l", "arg -i", "arg -c"], name)
            XCTAssertTrue(
                args.contains(
                    "__zen_mark $?; exec /bin/sh -c 'case \"${SHELL##*/}\" in csh|tcsh) exec \"$SHELL\" -l;; "
                        + "*) exec \"${SHELL:-/bin/sh}\" -l -i;; esac'"), "\(name): \(args)")
        }
    }

    func test_aConfiguredPosixShellOutsideTheKnownFamilies_stillReadsItsOwnScript() {
        let argv = PaneLaunchScript.argv(
            running: "make", in: ["/usr/bin/mksh", "-l", "-i"], closesOnExit: false, marksExit: true)

        XCTAssertEqual(Array(argv.prefix(4)), ["/usr/bin/mksh", "-l", "-i", "-c"])
    }
}
