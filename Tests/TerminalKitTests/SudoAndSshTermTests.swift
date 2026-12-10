import Foundation
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// sudo keeps TERMINFO and typed ssh sends xterm-256color, through the staged integration a pane's shell loads.
@Suite(.leakChecked)
struct SudoAndSshTermTests {
    // ghostty's bash integration needs a bash newer than macOS's /bin/bash 3.2, which ShellIntegrationLaunch skips.
    static let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    @Test func zsh_rewritesSshTermAndKeepsTerminfoAcrossSudo() throws {
        let output = try runInteractive(
            "/bin/zsh", typing: ["ssh host -p 22", "sudo vim", "sudo -e f", "TERM=screen ssh h"])

        #expect(output.contains("ssh TERM=xterm-256color args=host -p 22\n"))
        #expect(output.contains("sudo TERM=xterm-ghostty args=--preserve-env=TERMINFO vim\n"))
        #expect(output.contains("sudo TERM=xterm-ghostty args=-e f\n"))
        #expect(output.contains("ssh TERM=screen args=h\n"))
    }

    @Test(.enabled(if: SudoAndSshTermTests.modernBash != nil, "no bash 4 or newer, so the bash integration cannot run"))
    func bash_rewritesSshTermAndKeepsTerminfoAcrossSudo() throws {
        let bash = try #require(Self.modernBash)
        let output = try runInteractive(bash, typing: ["ssh host -p 22", "sudo vim"])

        #expect(output.contains("ssh TERM=xterm-256color args=host -p 22\n"))
        #expect(output.contains("sudo TERM=xterm-ghostty args=--preserve-env=TERMINFO vim\n"))
    }

    @Test func zsh_leavesTheUsersOwnSshAlias() throws {
        let output = try runInteractive(
            "/bin/zsh", typing: ["ssh host"], zshrc: "alias ssh='TERM=user-term command ssh'\n")

        #expect(output.contains("ssh TERM=user-term args=host\n"))
    }

    // An interactive shell that inherits the test's terminal takes it over and stops, so it runs in a session of its own.
    // Process starts its child as a group leader, which setsid refuses, so the session starts in a fork.
    static let newSession =
        "if (my $p = fork) { waitpid($p, 0); exit($? >> 8) } POSIX::setsid() or die; exec @ARGV or die"

    private func runInteractive(_ shell: String, typing commands: [String], zshrc: String = "") throws -> String {
        let resources = try #require(TerminalKitResources.ghosttyResourcesPath, "ghostty resources are not staged")
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-sudo-ssh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let stubs = home.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: stubs, withIntermediateDirectories: true)
        try zshrc.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        for name in ["ssh", "sudo"] {
            let stub = stubs.appendingPathComponent(name)
            try "#!/bin/sh\necho \"\(name) TERM=$TERM args=$*\"\n".write(to: stub, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        }
        let path = stubs.path + ":/usr/bin:/bin"
        let machine = MachineFacts(home: home.path, shell: nil, integration: resources)
        let launch = ShellIntegrationLaunch(
            argv: [shell, "-i"], on: machine, thisMac: ["PATH": path, "HOME": home.path], appBin: nil)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-MPOSIX", "-e", Self.newSession, "--"] + launch.argv
        process.environment = launch.environment.merging(["PATH": path, "HOME": home.path]) { $1 }
        process.currentDirectoryURL = home
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data((commands + ["exit"]).joined(separator: "\n").appending("\n").utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
