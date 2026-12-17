import ArgumentParser
import Foundation

struct CodexCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "codex",
        abstract: "Launch Codex with access to this pane’s ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Adds the pane’s sockets to the configured Codex permission profile and \
            uses a dedicated Codex server. With no configured permission profile, opts in to workspace write access. \
            Legacy sandbox settings and arguments that change the permission context are unsupported. Stops before \
            Codex starts when the pane's ZenTerm Server doesn't answer. Run plain codex to go on without zen. \
            For Codex's own help, run zen codex --workspace-access --help.
            """)

    @Flag(help: "Let Codex control ZenTerm panes under its configured permission profile.")
    var workspaceAccess = false

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Codex.")
    var arguments: [String] = []

    // Passthrough capture takes a leading `--help` as a Codex argument, so handle it here.
    func validate() throws {
        if !workspaceAccess, let first = arguments.first, ["--help", "-h"].contains(first) {
            throw CleanExit.helpRequest(self)
        }
    }

    func launchArguments(
        resolveSocketPath: (String) -> String,
        environment: [String: String],
        checkServer: (_ terminal: String, _ socket: String) throws -> Void = PaneServer.check,
        readConfiguration: ([String: String]) throws -> CodexConfiguration = CodexConfiguration.read,
        resolveAppSocket: ([String: String]) throws -> String? = {
            let app = try ConnectionOptions.runningApp(socket: nil, environment: $0)
            guard let client = app?.client, client.caller != nil else { return nil }
            return client.path
        }
    ) throws -> [String] {
        do {
            guard workspaceAccess else {
                throw ZenFailure.app("Use zen codex --workspace-access to grant pane control.")
            }
            guard let pane = environment[MachineServer.callerKey], !pane.isEmpty,
                let server = environment[PaneServer.socketKey], server.hasPrefix("/")
            else {
                throw ZenFailure.app("Run zen codex inside a ZenTerm pane with a server socket.")
            }

            try validateArguments()
            try checkServer(pane, server)
            let configuration = try readConfiguration(environment)
            var sockets = [server]
            if let app = try? resolveAppSocket(environment), app.hasPrefix("/"), app != server {
                sockets.append(app)
            }
            return try permissionArguments(
                configuration, environment: environment, sockets: sockets, resolveSocketPath: resolveSocketPath)
                + arguments
        } catch let failure as ZenFailure {
            throw failure.suggesting(plain: "codex")
        }
    }

    private func permissionArguments(
        _ configuration: CodexConfiguration, environment: [String: String], sockets: [String],
        resolveSocketPath: (String) -> String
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
        switch try configuration.socketPolicy(profile: profile, sockets: sockets, resolveSocketPath: resolveSocketPath)
        {
        case .profile:
            return ["--no-daemon", "-c", try "permissions={\(quoted(profile))={network={unix_sockets={\(allowed)}}}}"]
        case .proxy:
            let fallback = configuration.defaultPermissions == nil ? ["-c", #"default_permissions=":workspace""#] : []
            return ["--no-daemon"] + fallback + ["-c", "features.network_proxy.unix_sockets={\(allowed)}"]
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
        let valueOptions: Set<String> = [
            "-a", "-i", "-m", "-o", "--ask-for-approval", "--base", "--color", "--commit", "--image",
            "--local-provider",
            "--model", "--output-last-message", "--output-schema", "--title",
        ]
        let flags: Set<String> = [
            "-h", "-V", "--ephemeral", "--help", "--json", "--no-alt-screen", "--oss", "--search",
            "--skip-git-repo-check", "--strict-config", "--uncommitted", "--version",
        ]
        let unsupportedCommands: Set<String> = [
            "agents", "app", "app-server", "archive", "completion", "debug", "delete", "doctor", "exec-server",
            "features", "fork", "login", "logout", "mcp", "migrate-nfs-db", "migrate-rollouts", "plugin", "queue",
            "remote-control", "resume", "sandbox", "unarchive", "update",
        ]
        enum Invocation { case root, exec, review }
        enum OptionValues { case none, single, images }
        var invocation = Invocation.root
        var optionValues = OptionValues.none
        for argument in arguments.prefix(while: { $0 != "--" }) {
            if optionValues != .none, !argument.hasPrefix("-") || argument == "-" {
                if optionValues == .single { optionValues = .none }
                continue
            }
            optionValues = .none
            let flag = argument.prefix(while: { $0 != "=" })
            if valueOptions.contains(String(flag)) {
                if flag.count == argument.count {
                    optionValues = flag == "-i" || flag == "--image" ? .images : .single
                }
                continue
            }
            if argument.hasPrefix("-"), valueOptions.contains(String(argument.prefix(2))) {
                continue
            }
            let unsupported =
                switch invocation {
                case .root: unsupportedCommands.contains(argument)
                case .exec: argument == "resume" || argument == "fork"
                case .review: false
                }
            guard !unsupported, !argument.hasPrefix("-") || argument == "-" || flags.contains(String(flag)) else {
                throw ZenFailure.app("This Codex argument is unsupported by zen codex.")
            }
            if argument == "review" { invocation = .review }
            if invocation == .root, argument == "exec" || argument == "e" { invocation = .exec }
        }
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        try AgentLauncher.exec(
            "codex", displayName: "Codex",
            arguments: try launchArguments(
                resolveSocketPath: { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path },
                environment: environment),
            environment: environment)
    }
}
