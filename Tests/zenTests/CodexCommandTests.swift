import Foundation
import XCTest

@testable import zen

final class CodexCommandTests: XCTestCase {
    private let paneEnvironment = ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock"]

    private func configuration(_ json: String = "{}") throws -> CodexConfiguration {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(CodexConfiguration.self, from: Data(json.utf8))
    }

    private func assertNamesPlainCodex(_ error: Error) {
        XCTAssertTrue(
            (error as? ZenFailure)?.message.hasSuffix(" Run plain `codex` to go on without zen.") == true, "\(error)")
    }

    func test_aLeadingHelpFlagPrintsTheSameHelpAsTheHelpCommand() {
        func help(_ arguments: [String]) -> String {
            do {
                var command = try Zen.parseAsRoot(arguments)
                try command.run()
                return "\(arguments) printed no help"
            } catch {
                return Zen.fullMessage(for: error)
            }
        }
        for flag in ["--help", "-h"] {
            XCTAssertTrue(help(["codex", flag]).contains("USAGE: zen codex"), flag)
            XCTAssertEqual(help(["codex", flag]), help(["help", "codex"]), flag)
            XCTAssertEqual(Zen.exitCode(parsing: ["codex", flag]), 0, flag)
        }
    }

    func test_helpAfterWorkspaceAccessGoesToCodex() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access", "--help"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
            readConfiguration: { _ in try self.configuration() }, resolveAppSocket: { _ in nil })
        XCTAssertEqual(arguments.last, "--help")
    }

    func test_anUnreachableServerStopsTheLaunchBeforeCodexRuns() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let environment = ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": Zen.unreachableSocket]
        XCTAssertThrowsError(
            try command.launchArguments(
                resolveSocketPath: { $0 }, environment: environment,
                readConfiguration: { _ in
                    XCTFail("Codex ran with its pane's server out of reach.")
                    return try self.configuration()
                }, resolveAppSocket: { _ in nil })
        ) { error in
            XCTAssertEqual(
                error as? ZenFailure,
                .noInstance(
                    "Couldn't reach this pane's ZenTerm Server at \(Zen.unreachableSocket). "
                        + "Run plain `codex` to go on without zen."))
        }
    }

    func test_probeWaitsForCompleteRepliesAcrossChunks() throws {
        var replies = CodexConfiguration.ProbeReplies()
        XCTAssertFalse(
            replies.consume(
                Data(
                    """
                    not JSON
                    {"id":0,"result":{}}
                    {"id":2,"result":{"requirements":null}}
                    {"id":1,"result":{"config":{"default_permissions":":read-only"},"layers":[{
                    """.utf8)))
        XCTAssertFalse(replies.consume(Data(#""name":{"type":"user"},"config":{"padding":""#.utf8)))
        let chunk = Data(repeating: 0x78, count: 4096)
        for _ in 0..<16 {
            XCTAssertFalse(replies.consume(chunk))
        }
        XCTAssertFalse(replies.consume(Data(#""}}]}}"#.utf8)))
        XCTAssertTrue(replies.consume(Data("\n".utf8)))
        XCTAssertEqual(try replies.configuration().defaultPermissions, ":read-only")
    }

    func test_probeRejectsMissingPermissionFields() {
        for (config, requirements) in [("{}", #"{"requirements":null}"#), (#"{"default_permissions":null}"#, "{}")] {
            var replies = CodexConfiguration.ProbeReplies()
            let output = """
                {"id":1,"result":{"config":\(config),"layers":[]}}
                {"id":2,"result":\(requirements)}

                """
            XCTAssertTrue(replies.consume(Data(output.utf8)))
            XCTAssertThrowsError(try replies.configuration())
        }
    }

    func test_launchPreservesTheActiveProfileAndItsNetworkPolicy() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let environment = paneEnvironment.merging(["CODEX_PERMISSION_PROFILE": "workspace-secrets"]) { _, active in
            active
        }

        let settings = try configuration(
            """
            {
              "default_permissions": "workspace-secrets",
              "features": {"network_proxy": true},
              "permissions": {
                "workspace-secrets": {
                  "extends": "workspace-base",
                  "filesystem": {":workspace_roots": {"**/.env": "deny", "**/.env.*": "deny"}}
                },
                "workspace-base": {
                  "extends": ":workspace",
                  "network": {
                    "enabled": true,
                    "domains": {"github.com": "allow", "blocked.example": "deny"},
                    "unix_sockets": {"/tmp/other.sock": "allow"}
                  }
                }
              }
            }
            """)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: environment, checkServer: { _, _ in },
            readConfiguration: { _ in settings },
            resolveAppSocket: { _ in nil })

        XCTAssertEqual(
            arguments,
            [
                "--no-daemon", "-c",
                #"permissions={"workspace-secrets"={network={unix_sockets={"/tmp/server.sock" = "allow"}}}}"#,
            ])
    }

    func test_launchAddsSocketsToAProfileWithOnlyFilesystemRules() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let settings = try configuration(
            """
            {
              "default_permissions": "workspace-secrets",
              "permissions": {
                "workspace-secrets": {
                  "extends": ":workspace",
                  "filesystem": {":workspace_roots": {"**/.env": "deny"}}
                }
              }
            }
            """)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
            readConfiguration: { _ in settings },
            resolveAppSocket: { _ in nil })
        XCTAssertEqual(
            arguments,
            [
                "--no-daemon", "-c", "features.network_proxy=true", "-c",
                #"permissions={"workspace-secrets"={network={enabled=true,domains={},unix_sockets={"/tmp/server.sock" = "allow"}}}}"#,
            ])
    }

    func test_launchExtendsSocketRulesInTheProxyFeature() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let settings = try configuration(
            """
            {
              "default_permissions": "restricted",
              "features": {"network_proxy": {"enabled": true, "unix_sockets": {"/tmp/other.sock": "allow"}}},
              "permissions": {"restricted": {"extends": ":workspace", "network": {"enabled": true}}}
            }
            """)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
            readConfiguration: { _ in settings },
            resolveAppSocket: { _ in nil })
        XCTAssertEqual(
            arguments, ["--no-daemon", "-c", #"features.network_proxy.unix_sockets={"/tmp/server.sock" = "allow"}"#])
    }

    func test_launchUsesTheConfiguredProxyWithoutProfileNetworkRules() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        for profile in ["null", #"":read-only""#, #""custom""#] {
            let settings = try configuration(
                """
                {
                  "default_permissions": \(profile),
                  "features": {"network_proxy": {"enabled": true, "unix_sockets": {"/tmp/other.sock": "allow"}}},
                  "permissions": \(profile == #""custom""# ? #"{"custom":{"extends":":read-only"}}"# : "null")
                }
                """)
            let arguments = try command.launchArguments(
                resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
                readConfiguration: { _ in settings },
                resolveAppSocket: { _ in nil })
            let fallback = profile == "null" ? ["-c", #"default_permissions=":workspace""#] : []
            XCTAssertEqual(
                arguments,
                ["--no-daemon"] + fallback + [
                    "-c", #"features.network_proxy.unix_sockets={"/tmp/server.sock" = "allow"}"#,
                ])
        }
    }

    func test_launchUsesNearestNetworkSettingsInAProfileChain() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let settings = try configuration(
            """
            {
              "default_permissions": "child",
              "features": {"network_proxy": true},
              "permissions": {
                "child": {"extends": "parent", "network": {
                  "dangerously_allow_all_unix_sockets": false,
                  "unix_sockets": {"/tmp/server.sock": "allow"}
                }},
                "parent": {"extends": ":workspace", "network": {
                  "enabled": true, "dangerously_allow_all_unix_sockets": true,
                  "unix_sockets": {"/tmp/server.sock": "deny"}
                }}
              }
            }
            """)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
            readConfiguration: { _ in settings },
            resolveAppSocket: { _ in nil })
        XCTAssertEqual(
            arguments,
            ["--no-daemon", "-c", #"permissions={"child"={network={unix_sockets={"/tmp/server.sock" = "allow"}}}}"#])
    }

    func test_launchPassesBothPaneSocketsAndForwardsCodexArguments() throws {
        let forwarded = ["exec", "--", "check my pane"]
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"] + forwarded) as? CodexCommand)
        let environment = [
            "HC_TERMINAL_ID": "t7",
            "HC_TERMINAL_SOCKET": "/tmp/server.sock",
            "ZEN_CONTROL_SOCK": "/tmp/app’s \"preview\".sock",
        ]

        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: environment, checkServer: { _, _ in },
            readConfiguration: { _ in try self.configuration() },
            resolveAppSocket: { $0["ZEN_CONTROL_SOCK"] })
        XCTAssertEqual(arguments.first, "--no-daemon")
        XCTAssertTrue(arguments.contains("default_permissions=\"zen-term\""))
        XCTAssertTrue(arguments.contains("permissions.zen-term.extends=\":workspace\""))
        XCTAssertTrue(arguments.contains("permissions.zen-term.network.domains={}"))
        XCTAssertTrue(
            arguments.contains(
                #"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow", "/tmp/app’s \"preview\".sock" = "allow"}"#
            ))
        XCTAssertEqual(Array(arguments.suffix(forwarded.count)), forwarded)
    }

    func test_serverOnlyPaneDoesNotNeedAnAppSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment,
            checkServer: { _, _ in }, readConfiguration: { _ in try self.configuration() },
            resolveAppSocket: { _ in nil })
        XCTAssertTrue(arguments.contains(#"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow"}"#))
    }

    func test_launchRequiresAnExplicitWorkspaceOptIn() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex"]) as? CodexCommand)
        XCTAssertThrowsError(
            try command.launchArguments(
                resolveSocketPath: { $0 },
                environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock"])
        ) { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains("--workspace-access") == true)
            assertNamesPlainCodex(error)
        }
    }

    func test_launchUsesTheDiscoveredAppSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let environment = [
            "HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "/tmp/server.sock", "ZEN_CONTROL_SOCK": "/tmp/stale.sock",
        ]
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: environment, checkServer: { _, _ in },
            readConfiguration: { _ in try self.configuration() },
            resolveAppSocket: { _ in "/tmp/live.sock" })
        XCTAssertTrue(
            arguments.contains(
                #"permissions.zen-term.network.unix_sockets={"/tmp/server.sock" = "allow", "/tmp/live.sock" = "allow"}"#
            )
        )
    }

    func test_launchPreservesLeadingEndOfOptionsMarkerForDashPrefixedPrompts() throws {
        let command = try XCTUnwrap(
            try Zen.parseAsRoot(["codex", "--workspace-access", "--", "-literal prompt"]) as? CodexCommand)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment,
            checkServer: { _, _ in }, readConfiguration: { _ in try self.configuration() },
            resolveAppSocket: { _ in nil })
        XCTAssertEqual(Array(arguments.suffix(2)), ["--", "-literal prompt"])
    }

    func test_launchRequiresAPaneWithAnAbsoluteServerSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        XCTAssertThrowsError(
            try command.launchArguments(resolveSocketPath: { $0 }, environment: [:]), "", assertNamesPlainCodex)
        XCTAssertThrowsError(
            try command.launchArguments(
                resolveSocketPath: { $0 }, environment: ["HC_TERMINAL_ID": "t7", "HC_TERMINAL_SOCKET": "server.sock"]),
            "", assertNamesPlainCodex)
    }

    func test_rejectsLegacySettingsAndUnsupportedProfiles() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        for json in [
            #"{"sandbox_mode":"read-only"}"#,
            #"{"sandbox_workspace_write":{"network_access":true}}"#,
            #"{"default_permissions":":danger-full-access"}"#,
            #"{"default_permissions":"missing"}"#,
            #"{"default_permissions":"child","permissions":{"child":{"extends":"child"}}}"#,
            #"{"permissions":{"zen-term":{"extends":":workspace"}}}"#,
        ] {
            XCTAssertThrowsError(
                try command.launchArguments(
                    resolveSocketPath: { $0 }, environment: paneEnvironment,
                    checkServer: { _, _ in }, readConfiguration: { _ in try self.configuration(json) },
                    resolveAppSocket: { _ in nil }), json, assertNamesPlainCodex)
        }
    }

    func test_rejectsPolicyChangingCodexArgumentsBeforeReadingConfig() throws {
        for forwarded in [
            ["--sandbox", "workspace-write"], ["-sworkspace-write"], ["-p", "other"], ["-C/tmp"],
            ["exec", "--config=default_permissions=\":workspace\""], ["--disable", "network_proxy"],
            ["--worktree"], ["--remote", "unix://"], ["--approve-for-me"],
            ["--ignore-user-config"], ["--dangerously-bypass-approvals-and-sandbox"], ["resume", "--last"],
            ["exec", "-o", "update", "resume"], ["exec", "--model", "--sandbox=workspace-write"],
            ["exec", "prompt", "resume"], ["e", "fork"], ["prompt", "resume"],
            ["-i", "foo", "review", "--search", "resume"], ["exec", "--image", "foo", "review", "--json", "resume"],
            ["sandbox", "macos", "echo"],
        ] {
            let command = try XCTUnwrap(
                try Zen.parseAsRoot(["codex", "--workspace-access"] + forwarded) as? CodexCommand)
            XCTAssertThrowsError(
                try command.launchArguments(
                    resolveSocketPath: { $0 }, environment: paneEnvironment,
                    checkServer: { _, _ in },
                    readConfiguration: { _ in
                        XCTFail("A policy-changing argument reached the configuration probe.")
                        return try self.configuration()
                    })
            ) { error in
                XCTAssertTrue((error as? ZenFailure)?.message.contains("argument is unsupported") == true)
                assertNamesPlainCodex(error)
            }
        }
    }

    func test_forwardsSupportedOptionsWhoseValuesMatchSubcommands() throws {
        for forwarded in [
            ["exec", "-o", "update", "check the build"],
            ["exec", "--output-last-message=update", "check the build"],
            ["exec", "-oupdate", "check the build"],
            ["--model", "resume", "check the build"],
            ["-mgpt-5", "check the build"],
            ["-anever", "check the build"],
            ["exec", "--image", "update", "debug", "--", "check the build"],
            ["exec", "update"],
            ["exec", "debug"],
            ["review", "--base", "update", "--title", "resume"],
            ["review", "--uncommitted"],
            ["exec", "review", "--commit", "abc123"],
        ] {
            let command = try XCTUnwrap(
                try Zen.parseAsRoot(["codex", "--workspace-access"] + forwarded) as? CodexCommand)
            let arguments = try command.launchArguments(
                resolveSocketPath: { $0 }, environment: paneEnvironment,
                checkServer: { _, _ in }, readConfiguration: { _ in try self.configuration() },
                resolveAppSocket: { _ in nil })
            XCTAssertEqual(Array(arguments.suffix(forwarded.count)), forwarded)
        }
    }

    func test_rejectsCustomProfilesWithIncompatibleNetworkPolicies() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        for network in [
            #"{"enabled":false}"#,
            #"{"enabled":true,"unix_sockets":{"/tmp/server.sock":"deny"}}"#,
            #"{"enabled":true,"dangerously_allow_all_unix_sockets":true}"#,
        ] {
            let json = """
                {"default_permissions":"restricted","features":{"network_proxy":true},
                 "permissions":{"restricted":{"extends":":workspace","network":\(network)}}}
                """
            XCTAssertThrowsError(
                try command.launchArguments(
                    resolveSocketPath: { $0 }, environment: paneEnvironment,
                    checkServer: { _, _ in }, readConfiguration: { _ in try self.configuration(json) },
                    resolveAppSocket: { _ in nil }), network, assertNamesPlainCodex)
        }
    }

    func test_rejectsDeniedAliasOfTheServerSocket() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let settings = try configuration(
            """
            {"default_permissions":"restricted","features":{"network_proxy":true},
             "permissions":{"restricted":{"network":{"enabled":true,"unix_sockets":{"/alias.sock":"deny"}}}}}
            """)
        let paths = ["/tmp/server.sock": "/resolved.sock", "/alias.sock": "/resolved.sock"]
        XCTAssertThrowsError(
            try command.launchArguments(
                resolveSocketPath: { paths[$0] ?? $0 }, environment: paneEnvironment,
                checkServer: { _, _ in }, readConfiguration: { _ in settings }, resolveAppSocket: { _ in nil })
        ) { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains("socket policy conflicts") == true)
            assertNamesPlainCodex(error)
        }
    }

    func test_keepsExplicitReadOnlyProfile() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["codex", "--workspace-access"]) as? CodexCommand)
        let settings = try configuration(#"{"default_permissions":":read-only"}"#)
        let arguments = try command.launchArguments(
            resolveSocketPath: { $0 }, environment: paneEnvironment, checkServer: { _, _ in },
            readConfiguration: { _ in settings },
            resolveAppSocket: { _ in nil })
        XCTAssertTrue(arguments.contains(#"permissions.zen-term.extends=":read-only""#))
    }
}
