import ArgumentParser
import Foundation

struct AgyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agy",
        abstract: "Launch Antigravity with access to this pane's ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Passes an invocation-only --settings permission rule (command(zen)) \
            so Antigravity can run zen against this pane's ZenTerm sockets without weakening the terminal \
            sandbox for other commands or editing ~/.gemini/antigravity-cli/settings.json. Arguments pass \
            through to agy.
            """)

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Antigravity.")
    var arguments: [String] = []

    // Passthrough capture takes a leading `--help` as an agy argument, so handle it here.
    func validate() throws {
        if let first = arguments.first, ["--help", "-h"].contains(first) { throw CleanExit.helpRequest(self) }
    }

    func launchArguments(environment: [String: String]) throws -> [String] {
        _ = try AgentLauncher.paneServerSocket(in: environment, command: "zen agy")
        let settings = try Self.encodedSettings()
        return ["--settings", settings] + AgentLauncher.forwardedArguments(arguments)
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        try AgentLauncher.exec(
            "agy", displayName: "Antigravity", arguments: try launchArguments(environment: environment),
            environment: environment)
    }

    private struct Settings: Encodable {
        struct Permissions: Encodable {
            let allow: [String]
        }

        let permissions: Permissions
    }

    private static func encodedSettings() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Settings(permissions: .init(allow: ["command(zen)"])))
        return String(decoding: data, as: UTF8.self)
    }
}
