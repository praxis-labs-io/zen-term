import ServerKit
import XCTest

final class BashShellIntegrationTests: XCTestCase {
    func test_keptBashUsesItsNormalHistoryAndPreservesAnExportedOverride() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let integration = home.appendingPathComponent("shell-integration/bash")
        try FileManager.default.createDirectory(at: integration, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("printf 'startup sourced\\n'\n".utf8).write(to: integration.appendingPathComponent("ghostty.bash"))
        let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        if ProcessInfo.processInfo.environment["CI"] == "true" {
            _ = try XCTUnwrap(modernBash, "CI requires Homebrew Bash")
        }
        let script = PaneLaunchScript.argv(
            running: ":", in: [modernBash ?? "/bin/bash", "-i"], closesOnExit: false, marksExit: false, onMac: false)
        let command = try XCTUnwrap(script.last)
        let input = home.appendingPathComponent("input")
        try Data("printf 'history=%s\\n' \"$HISTFILE\"; exit\n".utf8).write(to: input)
        let override = home.appendingPathComponent("custom history").path
        for history in [nil, override] {
            var environment = ["HOME": home.path, "GHOSTTY_RESOURCES_DIR": home.path, "PATH": "/usr/bin:/bin"]
            environment["HISTFILE"] = history
            let process = Process()
            let output = Pipe()
            let commands = try FileHandle(forReadingFrom: input)
            defer { try? commands.close() }
            process.executableURL = URL(fileURLWithPath: script[0])
            process.arguments = ["--noprofile", "--norc", "-i", "-c", command]
            process.environment = environment
            process.standardInput = commands
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            if modernBash != nil { XCTAssertTrue(printed.contains("startup sourced\n"), printed) }
            XCTAssertTrue(
                printed.contains("history=\(history ?? home.appendingPathComponent(".bash_history").path)\n"), printed)
        }
    }
}
