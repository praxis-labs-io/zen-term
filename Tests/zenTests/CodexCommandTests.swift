import XCTest

@testable import zen

final class CodexCommandTests: XCTestCase {
    func test_launchPassesBothPaneSocketsAndForwardsCodexArguments() throws {
        let forwarded = ["exec", "--", "check my pane"]
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex"] + forwarded) as? CodexCommand)
        let environment = [
            "HC_TERMINAL_ID": "t7",
            "HC_TERMINAL_SOCKET": "/tmp/server.sock",
            "ZEN_CONTROL_SOCK": "/tmp/app’s \"preview\".sock",
        ]

        let arguments = try command.launchArguments(environment: environment)
        XCTAssertTrue(arguments.contains("default_permissions=\"zen-term\""))
        XCTAssertTrue(arguments.contains("permissions.zen-term.extends=\":workspace\""))
        XCTAssertTrue(
            arguments.contains(
                #"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow", "/tmp/app’s \"preview\".sock" = "allow"}"#
            ))
        XCTAssertEqual(Array(arguments.suffix(forwarded.count)), forwarded)
    }

    func test_serverOnlyPaneDoesNotNeedAnAppSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock"])
        XCTAssertTrue(arguments.contains(#"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow"}"#))
    }

    func test_launchRequiresAPaneWithAnAbsoluteServerSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex"]) as? CodexCommand)
        XCTAssertThrowsError(try command.launchArguments(environment: [:]))
        XCTAssertThrowsError(
            try command.launchArguments(environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "server.sock"]))
    }
}
