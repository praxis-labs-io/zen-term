import ArgumentParser
import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#endif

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
        ] + arguments
    }

    // Replaces zen so Codex owns the same terminal, signals and exit status.
    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        var command = ["/usr/bin/env"]
        if let executable = Bundle.main.executableURL {
            let folder = executable.resolvingSymlinksInPath().deletingLastPathComponent().path
            let path = environment["PATH"] ?? "/usr/bin:/bin"
            command.append("PATH=\(folder):\(path)")
        }
        command += ["codex"] + (try launchArguments(environment: environment))
        var argv = command.map { strdup($0) } + [nil]
        defer { for argument in argv { free(argument) } }
        #if os(Linux)
            signal(SIGPIPE, SIG_DFL)
        #endif
        _ = execv(command[0], &argv)
        let error = errno
        throw ZenFailure.app("Couldn't start Codex: \(String(cString: strerror(error))).")
    }
}
