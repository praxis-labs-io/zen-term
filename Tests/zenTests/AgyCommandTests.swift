import XCTest

@testable import zen

final class AgyCommandTests: XCTestCase {
    private let paneEnvironment = [
        "HC_TERMINAL_ID": "t7",
        "HC_TERMINAL_SOCKET": "/tmp/server.sock",
    ]

    func test_launchEncodesCommandZenAllowRuleAndForwardsArguments() throws {
        let forwarded = ["--mode=auto", "-p", "check my pane"]
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"] + forwarded) as? AgyCommand)

        let arguments = try command.launchArguments(environment: paneEnvironment)
        XCTAssertEqual(arguments.first, "--settings")
        let json = try XCTUnwrap(arguments.dropFirst().first)
        XCTAssertEqual(json, #"{"permissions":{"allow":["command(zen)"]}}"#)

        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let permissions = try XCTUnwrap(decoded["permissions"] as? [String: Any])
        XCTAssertEqual(permissions["allow"] as? [String], ["command(zen)"])
        XCTAssertEqual(Array(arguments.dropFirst(2)), forwarded)
    }

    func test_launchStripsLeadingPassthroughSeparator() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy", "--", "--help"]) as? AgyCommand)
        let arguments = try command.launchArguments(environment: paneEnvironment)
        XCTAssertEqual(Array(arguments.dropFirst(2)), ["--help"])
    }

    func test_helpFlagsPrintCommandHelpOutsideAPane() async {
        for flag in ["--help", "-h"] {
            let code = await Zen.exitCode(running: ["agy", flag])
            XCTAssertEqual(code, 0, flag)
        }
    }

    func test_launchRequiresAPaneWithAnAbsoluteServerSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"]) as? AgyCommand)
        for environment in [
            [:],
            ["HC_TERMINAL_ID": "", "HC_TERMINAL_SOCKET": "/tmp/server.sock"],
            ["HC_TERMINAL_ID": "t7"],
            ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "server.sock"],
        ] {
            XCTAssertThrowsError(try command.launchArguments(environment: environment)) { error in
                XCTAssertEqual(
                    (error as? ZenFailure)?.message,
                    "Run zen agy inside a ZenTerm pane with a server socket.")
            }
        }
    }

    func test_envCommandPrependsExecutableFolderToPath() {
        let executable = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")
        let withPath = AgentLauncher.envCommand(
            for: "agy", arguments: ["--sandbox"], environment: ["PATH": "/opt/homebrew/bin:/usr/bin"],
            executable: executable)
        XCTAssertEqual(
            withPath,
            [
                "/usr/bin/env", "PATH=/Applications/ZenTerm.app/Contents/MacOS:/opt/homebrew/bin:/usr/bin", "agy",
                "--sandbox",
            ])

        let withoutPath = AgentLauncher.envCommand(
            for: "agy", arguments: [], environment: [:], executable: executable)
        XCTAssertEqual(
            withoutPath,
            ["/usr/bin/env", "PATH=/Applications/ZenTerm.app/Contents/MacOS:/usr/bin:/bin", "agy"])
    }
}
