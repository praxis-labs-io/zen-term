import ArgumentParser
import Foundation

struct CodexCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "codex",
        abstract: "Launch Codex with access to this pane’s ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Adds the pane’s sockets to the configured Codex permission profile and \
            uses a dedicated Codex server. With no configured permission profile, opts in to workspace write access. \
            Legacy sandbox settings and arguments that change the permission context are unsupported.
            """)

    @Flag(help: "Let Codex control ZenTerm panes under its configured permission profile.")
    var workspaceAccess = false

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Codex.")
    var arguments: [String] = []

    func launchArguments(
        environment: [String: String],
        readConfiguration: ([String: String]) throws -> CodexConfiguration = CodexConfiguration.read,
        resolveAppSocket: ([String: String]) throws -> String? = {
            let app = try ConnectionOptions.runningApp(socket: nil, environment: $0)
            guard let client = app?.client, client.caller != nil else { return nil }
            return client.path
        }
    ) throws -> [String] {
        guard workspaceAccess else {
            throw ZenFailure.app("Use zen codex --workspace-access to grant pane control.")
        }
        guard let pane = environment[MachineServer.callerKey], !pane.isEmpty,
            let server = environment["HC_TERMINAL_SOCKET"], server.hasPrefix("/")
        else {
            throw ZenFailure.app("Run zen codex inside a ZenTerm pane with a server socket.")
        }

        try validateArguments()
        let configuration = try readConfiguration(environment)
        var sockets = [server]
        if let app = try? resolveAppSocket(environment), app.hasPrefix("/"), app != server {
            sockets.append(app)
        }
        return try permissionArguments(configuration, environment: environment, sockets: sockets) + arguments
    }

    private func permissionArguments(
        _ configuration: CodexConfiguration, environment: [String: String], sockets: [String]
    ) throws -> [String] {
        let profile = configuration.defaultPermissions ?? ":workspace"
        guard configuration.sandboxMode == nil, configuration.sandboxWorkspaceWrite == nil else {
            throw ZenFailure.app(
                "ZenTerm socket access requires a Codex permission profile in place of legacy sandbox settings.")
        }
        guard configuration.defaultPermissions != nil || configuration.permissions?.isEmpty != false else {
            throw ZenFailure.app("Couldn't select a Codex permission profile for ZenTerm socket access.")
        }
        if let active = environment["CODEX_PERMISSION_PROFILE"], active != configuration.defaultPermissions {
            throw ZenFailure.app("The active Codex permission profile differs from the configured profile.")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        func quoted(_ value: String) throws -> String {
            String(decoding: try encoder.encode(value), as: UTF8.self)
                .replacingOccurrences(of: "\u{007f}", with: "\\u007f")
        }
        let allowed = try sockets.map { try "\(quoted($0)) = \"allow\"" }.joined(separator: ", ")
        let builtIn = profile == ":workspace" || profile == ":read-only"
        switch try configuration.socketPolicy(profile: profile, sockets: sockets) {
        case .profile:
            return ["--no-daemon", "-c", try "permissions={\(quoted(profile))={network={unix_sockets={\(allowed)}}}}"]
        case .proxy:
            return ["--no-daemon", "-c", "features.network_proxy.unix_sockets={\(allowed)}"]
        case .restricted:
            break
        }
        if !builtIn {
            return [
                "--no-daemon",
                "-c", "features.network_proxy=true",
                "-c",
                try "permissions={\(quoted(profile))={network={enabled=true,domains={},unix_sockets={\(allowed)}}}}",
            ]
        }
        guard configuration.permissions?["zen-term"] == nil else {
            throw ZenFailure.app("The Codex permission profile name zen-term is reserved for built-in socket access.")
        }
        return [
            "--no-daemon",
            "-c", "default_permissions=\"zen-term\"",
            "-c", try "permissions.zen-term.extends=\(quoted(profile))",
            "-c", "permissions.zen-term.network.unix_sockets={\(allowed)}",
            "-c", "features.network_proxy=true",
            "-c", "permissions.zen-term.network.enabled=true",
            "-c", "permissions.zen-term.network.domains={}",
        ]
    }

    private func validateArguments() throws {
        let flags: Set<String> = [
            "-a", "-h", "-i", "-m", "-o", "-V", "--ask-for-approval", "--color", "--ephemeral", "--help", "--image",
            "--json", "--local-provider", "--model", "--no-alt-screen", "--oss", "--output-last-message",
            "--output-schema", "--search", "--skip-git-repo-check", "--strict-config", "--version",
        ]
        let unsupportedCommands: Set<String> = [
            "agents", "app", "app-server", "archive", "completion", "debug", "delete", "doctor", "exec-server",
            "features", "fork", "login", "logout", "mcp", "migrate-nfs-db", "migrate-rollouts", "plugin", "queue",
            "remote-control", "resume", "unarchive", "update",
        ]
        for argument in arguments.prefix(while: { $0 != "--" }) {
            let flag = argument.prefix(while: { $0 != "=" })
            guard !unsupportedCommands.contains(argument),
                !argument.hasPrefix("-") || argument == "-" || flags.contains(String(flag))
            else {
                throw ZenFailure.app(
                    "This Codex argument is unsupported by zen codex. Use Codex directly for other invocation modes.")
            }
        }
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        try AgentLauncher.exec(
            "codex", displayName: "Codex", arguments: try launchArguments(environment: environment),
            environment: environment)
    }
}
