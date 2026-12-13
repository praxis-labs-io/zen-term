import XCTest

@testable import zen

final class CodexCommandTests: XCTestCase {
    func test_launchPassesBothPaneSocketsAndForwardsCodexArguments() throws {
        let forwarded = ["exec", "--", "check my pane"]
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"] + forwarded) as? CodexCommand)
        let environment = [
            "HC_TERMINAL_ID": "t7",
            "HC_TERMINAL_SOCKET": "/tmp/server.sock",
            "ZEN_CONTROL_SOCK": "/tmp/app’s \"preview\".sock",
        ]

        let arguments = try command.launchArguments(environment: environment) {
            $0["ZEN_CONTROL_SOCK"]
        }
        XCTAssertEqual(arguments.first, "--no-daemon")
        XCTAssertTrue(arguments.contains("default_permissions=\"zen-term\""))
        XCTAssertTrue(arguments.contains("permissions.zen-term.extends=\":workspace\""))
        XCTAssertTrue(
            arguments.contains(
                #"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow", "/tmp/app’s \"preview\".sock" = "allow"}"#
            ))
        XCTAssertEqual(Array(arguments.suffix(forwarded.count)), forwarded)
    }

    func test_serverOnlyPaneDoesNotNeedAnAppSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            environment: ["HC_TERMINAL_ID": "codex-fixture-no-app", "HC_TERMINAL_SOCKET": "/tmp/server.sock"])
        XCTAssertTrue(arguments.contains(#"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow"}"#))
    }

    func test_launchRequiresAnExplicitWorkspaceOptIn() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex"]) as? CodexCommand)
        XCTAssertThrowsError(
            try command.launchArguments(
                environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock"])
        ) { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains("--workspace-access") == true)
        }
    }

    func test_launchUsesTheDiscoveredAppSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let environment = [
            "HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock", "ZEN_CONTROL_SOCK": "/tmp/stale.sock",
        ]
        let arguments = try command.launchArguments(environment: environment) { _ in "/tmp/live.sock" }
        XCTAssertTrue(
            arguments.contains(
                #"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow", "/tmp/live.sock" = "allow"}"#
            )
        )
    }

    func test_launchStripsLeadingPassthroughSeparator() throws {
        let command = try XCTUnwrap(
            try Zen.parseAsRoot(["codex", "--workspace-access", "--", "-m", "o3"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            environment: ["HC_TERMINAL_ID": "codex-fixture-no-app", "HC_TERMINAL_SOCKET": "/tmp/server.sock"])
        XCTAssertEqual(Array(arguments.suffix(2)), ["-m", "o3"])
        XCTAssertFalse(arguments.contains("--"))
    }

    func test_launchRequiresAPaneWithAnAbsoluteServerSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        XCTAssertThrowsError(try command.launchArguments(environment: [:]))
        XCTAssertThrowsError(
            try command.launchArguments(environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "server.sock"]))
    }
}
