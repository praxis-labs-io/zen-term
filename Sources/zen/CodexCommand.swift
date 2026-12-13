import ArgumentParser
import ControlProtocol
import Darwin
import Foundation

struct CodexCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "codex",
        abstract: "Launch Codex with access to this pane’s ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Selects an invocation-only Codex permissions profile that extends workspace \
            access and allows the pane’s ZenTerm Server and app sockets. Arguments are passed through to Codex. \
            Legacy Codex sandbox settings take precedence over permission profiles.
            """)

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Codex.")
    var arguments: [String] = []

    func launchArguments(environment: [String: String]) throws -> [String] {
        guard let pane = environment[MachineServer.callerKey], !pane.isEmpty,
            let server = environment["HC_TERMINAL_SOCKET"], server.hasPrefix("/")
        else {
            throw ZenFailure.app("Run zen codex inside a ZenTerm pane with a server socket.")
        }

        var sockets = [server]
        if let app = environment[ControlEndpoint.environmentKey], app.hasPrefix("/"), app != server {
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
            "-c", "default_permissions=\"zen-term\"",
            "-c", "features.network_proxy=true",
            "-c", "permissions.zen-term.extends=\":workspace\"",
            "-c", "permissions.zen-term.network.enabled=true",
            "-c", "permissions.zen-term.network.unix_sockets={\(allowed)}",
        ] + arguments
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        var command = ["/usr/bin/env"]
        if let executable = Bundle.main.executableURL {
            let folder = executable.resolvingSymlinksInPath().deletingLastPathComponent().path
            let path = environment["PATH"] ?? "/usr/bin:/bin"
            command.append("PATH=\(folder):\(path)")
        }
        command += ["codex"] + (try launchArguments(environment: environment))
        // Replace zen so Codex owns the same terminal, signals and exit status.
        var argv = command.map { strdup($0) } + [nil]
        defer { for argument in argv { free(argument) } }
        _ = execv(command[0], &argv)
        let error = errno
        throw ZenFailure.app("Couldn't start Codex: \(String(cString: strerror(error))).")
    }
}
