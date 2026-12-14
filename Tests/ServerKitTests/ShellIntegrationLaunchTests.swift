import XCTest

@testable import ServerKit
@testable import TerminalKit

// What ShellIntegrationLaunch sends for this Mac and for another machine, below any surface.
final class ShellIntegrationLaunchTests: XCTestCase {
    private let remote = MachineFacts(
        home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: "/home/deploy/ghostty")

    func test_aShellOnThisMacFindsTheAppsBinariesOnItsPath() {
        let bin = "/Applications/ZenTerm.app/Contents/MacOS"
        let launch = ShellIntegrationLaunch(
            argv: ["/bin/zsh", "-l"], on: .thisMac(reported: nil), thisMac: ["PATH": "/usr/bin:/bin"], appBin: bin)

        XCTAssertEqual(launch.environment["GHOSTTY_BIN_DIR"], bin)
        XCTAssertEqual(launch.environment["PATH"], "/usr/bin:/bin:" + bin)
    }

    func test_aZenTermStartedFromAnotherZenTermsPane_dropsThatAppsBinariesFromEveryPathList() {
        let outer = "/Applications/ZenTerm.app/Contents/MacOS"
        let own = "/repo/.build/out/Products/Debug"
        let environment = [
            "PATH": "/usr/bin:/opt/zen/bin:\(outer):/bin",
            "__MISE_ORIG_PATH": "/usr/bin:\(outer)",
            "GHOSTTY_BIN_DIR": outer,
            "HOME": "/Users/me",
        ]

        XCTAssertEqual(
            ShellIntegrationLaunch.environmentWithoutLaunchingApp(in: environment, own: own),
            ["PATH": "/usr/bin:/opt/zen/bin:/bin", "__MISE_ORIG_PATH": "/usr/bin", "GHOSTTY_BIN_DIR": own])
    }

    func test_aZenTermStartedFromItsOwnPaneOrWithNoAppFolder_keepsItsEnvironment() {
        let own = "/Applications/ZenTerm.app/Contents/MacOS"
        let path = "/usr/bin:/opt/zen/bin:\(own)"
        func removed(_ environment: [String: String]) -> [String: String] {
            ShellIntegrationLaunch.environmentWithoutLaunchingApp(in: environment, own: own)
        }

        XCTAssertEqual(removed(["PATH": path]), [:])
        XCTAssertEqual(removed(["PATH": path, "GHOSTTY_BIN_DIR": own]), [:])
        XCTAssertEqual(removed(["PATH": path, "MANPATH": ":/opt/man", "GHOSTTY_BIN_DIR": ""]), [:])
    }

    func test_aShellOnAnotherMachineGetsNoPathAndNoAppBinaries() {
        let launch = ShellIntegrationLaunch(argv: ["/usr/bin/zsh", "-l"], on: remote, thisMac: nil, appBin: nil)

        XCTAssertNil(launch.environment["PATH"])
        XCTAssertNil(launch.environment["GHOSTTY_BIN_DIR"])
        XCTAssertEqual(launch.environment["ZDOTDIR"], "/home/deploy/ghostty/shell-integration/zsh")
        XCTAssertEqual(launch.environment["TERMINFO"], "/home/deploy/terminfo")
    }

    func test_applesBashRunsUnchanged() {
        var mac = remote
        for os in [nil, "macos"] {
            mac.os = os
            let launch = ShellIntegrationLaunch(argv: ["/bin/bash", "-l"], on: mac, thisMac: nil, appBin: nil)
            XCTAssertNil(launch.shell, "\(os ?? "unreported")")
            XCTAssertEqual(launch.argv, ["/bin/bash", "-l"])
            XCTAssertNil(launch.environment["ENV"])
            XCTAssertEqual(launch.environment["TERM"], "xterm-256color")
        }
    }

    func test_aLinuxBashLaunchPreservesSettingsAndChecksTheStartupFileOnTheMachine() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let integration = home.appendingPathComponent("shell-integration/bash")
        try FileManager.default.createDirectory(at: integration, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let bash = home.appendingPathComponent("bash")
        let standIn = #"""
            #!/bin/sh
            printf '%s\n' "$1" "$HISTFILE" "${GHOSTTY_BASH_ENV-$ENV}"
            if [ "${GHOSTTY_BASH_INJECT-}" = 1 ]; then . "$ENV"; fi
            """#
        try Data(standIn.utf8).write(to: bash)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bash.path)
        let facts = MachineFacts(home: home.path, shell: nil, integration: home.path, os: "linux")
        let launch = ShellIntegrationLaunch(argv: [bash.path, "-l"], on: facts, thisMac: nil, appBin: nil)
        let startup = integration.appendingPathComponent("ghostty.bash")
        for installed in [false, true] {
            if installed { try Data("printf 'startup sourced\\n'\n".utf8).write(to: startup) }
            let output = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: launch.argv[0])
            process.arguments = Array(launch.argv.dropFirst())
            process.environment = [
                "HOME": home.path, "ENV": "/user-env", "HISTFILE": "/user-history", "PATH": "/bin:/usr/bin",
            ]
            .merging(launch.environment) { $1 }
            process.standardOutput = output
            try process.run()
            let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertEqual(
                printed,
                installed ? "--posix\n/user-history\n/user-env\nstartup sourced\n" : "-l\n/user-history\n/user-env\n")
        }
    }

    func test_aLinuxMachineTakesTerminfoFromItsFact_orSetsNone() {
        var linux = remote
        linux.os = "linux"
        linux.terminfo = "/home/deploy/.terminfo"
        let found = ShellIntegrationLaunch(argv: ["/usr/bin/zsh"], on: linux, thisMac: nil, appBin: nil)
        XCTAssertEqual(found.environment["TERMINFO"], "/home/deploy/.terminfo")
        XCTAssertEqual(found.environment["TERM"], "xterm-256color")

        linux.terminfo = nil
        let missing = ShellIntegrationLaunch(argv: ["/usr/bin/zsh"], on: linux, thisMac: nil, appBin: nil)
        XCTAssertNil(missing.environment["TERMINFO"])
        XCTAssertEqual(missing.environment["TERM"], "xterm-256color")
    }

    func test_aLinuxMachineUsesItsTerminfoWithoutShellIntegration() {
        let linux = MachineFacts(
            home: "/home/deploy", shell: nil, integration: nil, os: "linux", terminfo: "/home/deploy/.terminfo")
        let launch = ShellIntegrationLaunch(argv: ["/bin/bash", "-l"], on: linux, thisMac: nil, appBin: nil)

        XCTAssertNil(launch.shell)
        XCTAssertEqual(launch.environment["TERMINFO"], "/home/deploy/.terminfo")
    }

    func test_aMacKeepsItsAppsTerminfo_overItsFact() {
        var mac = remote
        mac.os = "macos"
        mac.terminfo = "/home/deploy/.terminfo"
        let launch = ShellIntegrationLaunch(argv: ["/usr/bin/zsh"], on: mac, thisMac: nil, appBin: nil)
        XCTAssertEqual(launch.environment["TERMINFO"], "/home/deploy/terminfo")
    }

    func test_bashKeepsItsHistoryInTheMachinesHome() {
        let launch = ShellIntegrationLaunch(argv: ["/usr/bin/bash", "-l"], on: remote, thisMac: nil, appBin: nil)

        XCTAssertEqual(launch.shell, .bash)
        XCTAssertEqual(launch.environment["HISTFILE"], "/home/deploy/.bash_history")
        XCTAssertEqual(launch.environment["ENV"], "/home/deploy/ghostty/shell-integration/bash/ghostty.bash")
    }

    func test_thisMacsOwnValuesAreKept() throws {
        let r = try XCTUnwrap(TerminalKitResources.ghosttyResourcesPath, "ghostty resources are not staged")
        let mac = MachineFacts(home: "/Users/nobody", shell: nil, integration: r)
        let inherited = [
            "ZDOTDIR": "/z", "ENV": "/e", "XDG_DATA_DIRS": "/d", "MANPATH": "/m", "HISTFILE": "/h",
        ]
        let zsh = ShellIntegrationLaunch(
            argv: ["zsh"], on: mac, thisMac: inherited, appBin: ShellIntegrationLaunch.executableDirectory)
        XCTAssertEqual(zsh.environment["GHOSTTY_ZSH_ZDOTDIR"], "/z")
        XCTAssertEqual(zsh.environment["MANPATH"], "/m:\(r)/../man")
        let bash = ShellIntegrationLaunch(
            argv: ["bash"], on: mac, thisMac: inherited, appBin: ShellIntegrationLaunch.executableDirectory)
        XCTAssertEqual(bash.environment["GHOSTTY_BASH_ENV"], "/e")
        XCTAssertNil(bash.environment["HISTFILE"])
        let fish = ShellIntegrationLaunch(
            argv: ["fish"], on: mac, thisMac: inherited, appBin: ShellIntegrationLaunch.executableDirectory)
        XCTAssertEqual(fish.environment["XDG_DATA_DIRS"], "\(r)/shell-integration:/d:\(r)/..")
    }

    func test_aMissingIntegrationOnThisMacRunsTheShellUnchanged() {
        let missing = MachineFacts(home: "/Users/nobody", shell: nil, integration: "/missing/ghostty")
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(
                argv: argv, on: missing, thisMac: ["ZDOTDIR": "/z"], appBin: ShellIntegrationLaunch.executableDirectory)
            XCTAssertNil(launch.shell, "\(argv)")
            XCTAssertEqual(launch.argv, argv)
            XCTAssertNil(launch.environment["ZDOTDIR"])
            XCTAssertNil(launch.environment["ENV"])
            XCTAssertNil(launch.environment["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"])
            XCTAssertEqual(launch.environment["TERM"], "xterm-256color")
        }
    }

    func test_anotherMachinesDataAndManualFoldersAreExtendedFromTheirDefaults() {
        let fish = ShellIntegrationLaunch(argv: ["fish"], on: remote, thisMac: nil, appBin: nil)

        XCTAssertEqual(
            fish.environment["XDG_DATA_DIRS"],
            "/home/deploy/ghostty/shell-integration:/usr/local/share:/usr/share:/home/deploy/ghostty/..")
        XCTAssertEqual(fish.environment["MANPATH"], ":/home/deploy/ghostty/../man")
    }

    func test_aMachineWithNoIntegrationRunsTheShellPlain() {
        var plain = remote
        plain.integration = nil
        for argv in [["zsh"], ["bash"], ["fish"], ["nu"]] {
            let launch = ShellIntegrationLaunch(argv: argv, on: plain, thisMac: nil, appBin: nil)
            XCTAssertNil(launch.shell, "\(argv)")
            XCTAssertEqual(launch.argv, argv)
            XCTAssertEqual(launch.environment, [:], "\(argv)")
        }
    }
}
