import ArgumentParser
import Foundation

struct CodexCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "codex",
        abstract: "Launch Codex with access to this pane’s ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Requires an opt-in to workspace write access and the pane’s ZenTerm sockets. \
            The profile applies to this invocation, with a dedicated Codex server for the pane. Arguments pass \
            through to Codex. Legacy Codex sandbox settings take precedence over permission profiles.
            """)

    @Flag(help: "Use workspace write access and let Codex control ZenTerm panes.")
    var workspaceAccess = false

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Codex.")
    var arguments: [String] = []

    func launchArguments(
        environment: [String: String],
        resolveAppSocket: ([String: String]) throws -> String? = {
            let app = try ConnectionOptions.runningApp(socket: nil, environment: $0)
            guard let client = app?.client, client.caller != nil else { return nil }
            return client.path
        }
    ) throws -> [String] {
        guard workspaceAccess else {
            throw ZenFailure.app("Use zen codex --workspace-access to grant workspace write access and pane control.")
        }
        guard let pane = environment[MachineServer.callerKey], !pane.isEmpty,
            let server = environment["HC_TERMINAL_SOCKET"], server.hasPrefix("/")
        else {
            throw ZenFailure.app("Run zen codex inside a ZenTerm pane with a server socket.")
        }

        var sockets = [server]
        if let app = try? resolveAppSocket(environment), app != server {
            sockets.append(app)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let allowed = try sockets.map {
            let quoted = String(decoding: try encoder.encode($0), as: UTF8.self)
                .replacingOccurrences(of: "\u{007f}", with: "\\u007f")
            return "\(quoted) = \"allow\""
        }.joined(separator: ", ")
        return [
            "--no-daemon",
            "-c", "default_permissions=\"zen-term\"",
            "-c", "features.network_proxy=true",
            "-c", "permissions.zen-term.extends=\":workspace\"",
            "-c", "permissions.zen-term.network.enabled=true",
            "-c", "permissions.zen-term.network.domains={}",
            "-c", "permissions.zen-term.network.unix_sockets={\(allowed)}",
        ] + AgentLauncher.forwardedArguments(arguments)
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        try AgentLauncher.exec(
            "codex", displayName: "Codex", arguments: try launchArguments(environment: environment),
            environment: environment)
    }
}
