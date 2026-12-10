import Foundation
import ServerKit
import XCTest

final class ConfiguredShellTests: XCTestCase {
    private func shell(in text: String) throws -> ConfiguredShell {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try text.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        return ConfiguredShell.read(url)
    }

    func test_aConfiguredShellWithArguments_startsAsWritten() throws {
        let read = try shell(in: "font-size = 13\nshell = /opt/bin/fish  # mine\nshell-args = -l  -i\n")

        XCTAssertEqual(read, ConfiguredShell(program: "/opt/bin/fish", arguments: ["-l", "-i"]))
        XCTAssertEqual(read.argv(accountShell: "/bin/zsh"), ["/opt/bin/fish", "-l", "-i"])
    }

    func test_aConfiguredShellWithoutArguments_startsAsALoginShell() throws {
        let read = try shell(in: "shell = /opt/bin/fish\n")

        XCTAssertEqual(read.argv(accountShell: "/bin/zsh"), PaneLaunchScript.loginArgv("/opt/bin/fish"))
    }

    func test_noConfiguredShell_startsTheAccountsShell() throws {
        let read = try shell(in: "shell =\n")

        XCTAssertNil(read.program)
        XCTAssertEqual(read.argv(accountShell: "/bin/zsh"), PaneLaunchScript.loginArgv("/bin/zsh"))
    }

    func test_aMissingFile_namesNoShell() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        XCTAssertEqual(ConfiguredShell.read(missing), ConfiguredShell())
    }

    func test_takeLeavesAnyOtherKeyAlone() {
        var read = ConfiguredShell()

        XCTAssertFalse(read.take("font-size", "13"))
        XCTAssertTrue(read.take("shell", "/bin/bash"))
        XCTAssertEqual(read.program, "/bin/bash")
    }
}
