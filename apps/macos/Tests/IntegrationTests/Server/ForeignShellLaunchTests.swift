import ServerKit
import XCTest
import ZenTermCore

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
        let launch = shellIntegrationLaunch(argv: argv, on: facts, thisMachine: nil, appBin: nil)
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

    func test_aCommandThatClosesItsPaneUnderNu_endsWithItsStatus_andStartsNoShell() throws {
        let nu = try standIn("nu")
        let started = try start(in: [nu, "-l", "-i"], closesOnExit: true, command: "exit 3")

        XCTAssertEqual(started.status, 3)
        XCTAssertTrue(started.output.contains("\u{1b}]133;D;3\u{07}"), started.output)
        XCTAssertNil(started.shellRecord)
    }
}
