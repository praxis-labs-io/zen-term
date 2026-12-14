import ServerKit
import XCTest

final class ShellIntegrationRearmTests: XCTestCase {
    private func keptTail(in shellArgv: [String]) -> String {
        let script = PaneLaunchScript.argv(running: "make", in: shellArgv, closesOnExit: false, marksExit: false)
        return script.last?.components(separatedBy: "make; ").last ?? ""
    }

    func test_zshRestagesItsIntegrationBeforeItsExec_andAppleBashFishAndShExecPlain() {
        XCTAssertEqual(
            keptTail(in: ["/bin/zsh", "-l", "-i"]),
            "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
                + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
                + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; exec /bin/zsh -l -i")
        for shell in ["/bin/bash", "/opt/homebrew/bin/fish", "/bin/sh"] {
            XCTAssertEqual(keptTail(in: [shell, "-l", "-i"]), "exec \(shell) -l -i", shell)
        }
    }

    func test_nuAndElvishRestageTheirIntegrationsDataDirectory_andNuLoadsItsModule() {
        let restage =
            "if [ -n \"${GHOSTTY_RESOURCES_DIR-}\" ] && [ -d \"$GHOSTTY_RESOURCES_DIR/shell-integration\" ]; then "
            + "export GHOSTTY_SHELL_INTEGRATION_XDG_DIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration\"; "
            + "export XDG_DATA_DIRS=\"$GHOSTTY_SHELL_INTEGRATION_XDG_DIR${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}\"; "
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/nu", "-l", "-i"]),
            restage + "exec /opt/bin/nu --execute 'use ghostty *' -l -i; fi; exec /opt/bin/nu -l -i")
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/elvish"]), restage + "exec /opt/bin/elvish; fi; exec /opt/bin/elvish")
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/nu", "--command", "x"]),
            restage + "exec /opt/bin/nu --command x; fi; exec /opt/bin/nu --command x")
    }

    func test_keptBashUsesItsNormalHistoryAndPreservesAnExportedOverride() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let integration = home.appendingPathComponent("shell-integration/bash")
        try FileManager.default.createDirectory(at: integration, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("printf 'startup sourced\\n'\n".utf8).write(to: integration.appendingPathComponent("ghostty.bash"))
        let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
            FileManager.default.isExecutableFile(atPath: $0)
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

    func test_aConfiguredPosixShellOutsideTheKnownFamilies_stillReadsItsOwnScript() {
        let argv = PaneLaunchScript.argv(
            running: "make", in: ["/usr/bin/mksh", "-l", "-i"], closesOnExit: false, marksExit: true)

        XCTAssertEqual(Array(argv.prefix(4)), ["/usr/bin/mksh", "-l", "-i", "-c"])
    }
}
