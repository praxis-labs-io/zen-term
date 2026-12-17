import XCTest

@testable import zen

final class AgyCommandTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("agy-\(UUID().uuidString)")
    private var settingsFile: URL { home.appendingPathComponent(".gemini/antigravity-cli/settings.json") }
    private var paneEnvironment: [String: String] {
        ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock", "HOME": home.path]
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(
            at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func passedSettings() throws -> String {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"]) as? AgyCommand)
        let arguments = try command.launchArguments(environment: paneEnvironment, checkServer: { _, _ in })
        XCTAssertEqual(arguments.first, "--settings")
        return try XCTUnwrap(arguments.dropFirst().first)
    }

    func test_launchAddsZenToTheUsersAllowRulesAndNamesNoOtherList() throws {
        let saved = Data(
            #"""
            {"model": "m", "trustedWorkspaces": ["/w"], "permissions": {
              "allow": ["command(gh)", "mcp(linear/get_issue)"],
              "ask": ["command(gh pr merge)"],
              "deny": ["command(rm)"]
            }}
            """#.utf8)
        try saved.write(to: settingsFile)

        XCTAssertEqual(
            try passedSettings(),
            #"{"permissions":{"allow":["command(gh)","mcp(linear/get_issue)","command(zen)"]}}"#)
        XCTAssertEqual(try Data(contentsOf: settingsFile), saved)
    }

    func test_launchLeavesAUsersOwnZenRuleInPlace() throws {
        for (saved, passed) in [
            (#"{"allow":["command(zen)","command(gh)"]}"#, #"{"allow":["command(zen)","command(gh)"]}"#),
            (#"{"allow":["command(gh)"],"ask":["command(zen)"]}"#, #"{"allow":["command(gh)"]}"#),
            (#"{"ask":["command(zen)"]}"#, "{}"),
        ] {
            try Data(#"{"permissions":\#(saved)}"#.utf8).write(to: settingsFile)
            XCTAssertEqual(try passedSettings(), #"{"permissions":\#(passed)}"#)
        }
    }

    func test_launchAllowsOnlyZenWhenTheUserHasNoRules() throws {
        let zenOnly = #"{"permissions":{"allow":["command(zen)"]}}"#
        XCTAssertEqual(try passedSettings(), zenOnly, "missing file")
        for settings in ["{}", #"{"permissions":null}"#, #"{"permissions":{}}"#] {
            try Data(settings.utf8).write(to: settingsFile)
            XCTAssertEqual(try passedSettings(), zenOnly, settings)
        }
    }

    func test_launchRefusesSettingsItCannotRead() throws {
        for settings in ["", #"{"permissions":{"allow":["#, #"{"permissions":{"allow":"command(rm)"}}"#] {
            try Data(settings.utf8).write(to: settingsFile)
            XCTAssertThrowsError(try passedSettings(), settings) { error in
                let message = (error as? ZenFailure)?.message ?? ""
                XCTAssertTrue(message.contains(settingsFile.path), settings)
            }
        }

        try FileManager.default.removeItem(at: settingsFile)
        try FileManager.default.createDirectory(at: settingsFile, withIntermediateDirectories: false)
        XCTAssertThrowsError(try passedSettings(), "unreadable") { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains(settingsFile.path) == true)
        }
    }

    func test_launchEncodesCommandZenAllowRuleAndForwardsArguments() throws {
        let forwarded = ["--mode=auto", "-p", "check my pane"]
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"] + forwarded) as? AgyCommand)

        let arguments = try command.launchArguments(environment: paneEnvironment, checkServer: { _, _ in })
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
        let arguments = try command.launchArguments(environment: paneEnvironment, checkServer: { _, _ in })
        XCTAssertEqual(Array(arguments.dropFirst(2)), ["--help"])
    }

    func test_helpFlagsPrintCommandHelp() {
        for flag in ["--help", "-h"] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["agy", flag])) { error in
                XCTAssertTrue(Zen.fullMessage(for: error).contains("USAGE: zen agy"), "\(flag) prints agy's help")
            }
            XCTAssertEqual(Zen.exitCode(parsing: ["agy", flag]), 0, flag)
        }
    }

    func test_launchRequiresAPane() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"]) as? AgyCommand)
        let withoutServer = ["HC_TERMINAL_ID": "t7", "HOME": home.path]
        for environment in [[:], ["HC_TERMINAL_ID": ""], withoutServer] {
            XCTAssertThrowsError(try command.launchArguments(environment: environment, checkServer: { _, _ in })) {
                error in
                XCTAssertEqual(
                    (error as? ZenFailure)?.message,
                    "Run zen agy inside a ZenTerm pane with a server socket. Run plain `agy` to go on without zen.")
            }
        }
    }

    func test_anUnreachableServerStopsTheLaunch() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"]) as? AgyCommand)
        let environment = ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": Zen.unreachableSocket, "HOME": home.path]
        XCTAssertThrowsError(try command.launchArguments(environment: environment)) { error in
            XCTAssertEqual(
                error as? ZenFailure,
                .noInstance(
                    "Couldn't reach this pane's ZenTerm Server at \(Zen.unreachableSocket). "
                        + "Run plain `agy` to go on without zen."))
        }
    }

    func test_launchRejectsCallerSuppliedSettingsFlags() throws {
        for forwarded in [
            ["--settings", "{}"],
            ["--settings={}"],
            ["-settings", "custom.json"],
            ["-settings=custom.json"],
            ["--", "--settings", "{}"],
            ["--sandbox", "--settings={}"],
            ["--remote-agent", "--settings", "{}"],
            ["-p", "--", "--settings", "{}"],
            ["--mode=auto", "--settings", "{}"],
        ] {
            let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"] + forwarded) as? AgyCommand)
            XCTAssertThrowsError(
                try command.launchArguments(environment: paneEnvironment, checkServer: { _, _ in }), "\(forwarded)"
            ) { error in
                let message = (error as? ZenFailure)?.message ?? ""
                XCTAssertTrue(message.contains("--settings"), "\(forwarded)")
                XCTAssertTrue(message.contains("command(zen)"), "\(forwarded)")
            }
        }

        for allowed in [
            ["--sandbox", "--", "--settings"],
            ["-p", "--settings"],
            ["--prompt", "--settings={}"],
            ["plugin", "list", "--settings"],
        ] {
            let command = try XCTUnwrap(try Zen.parseAsRoot(["agy"] + allowed) as? AgyCommand)
            let arguments = try command.launchArguments(environment: paneEnvironment, checkServer: { _, _ in })
            XCTAssertEqual(Array(arguments.dropFirst(2)), allowed)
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
