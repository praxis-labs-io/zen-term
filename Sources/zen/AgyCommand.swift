import ArgumentParser
import Foundation

struct AgyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agy",
        abstract: "Launch Antigravity with access to this pane's ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Passes an invocation-only --settings permission rule (command(zen)) \
            so Antigravity can run zen commands without prompting or editing ~/.gemini/antigravity-cli/settings.json. \
            Programs launched in ZenTerm panes run with the pane shell's permissions; Antigravity's own sandbox \
            setting stays unchanged. Arguments pass through to agy, except --settings.
            """)

    @Argument(parsing: .captureForPassthrough, help: "Arguments to pass to Antigravity.")
    var arguments: [String] = []

    // Passthrough capture takes a leading `--help` as an agy argument, so handle it here.
    func validate() throws {
        if let first = arguments.first, ["--help", "-h"].contains(first) { throw CleanExit.helpRequest(self) }
    }

    func launchArguments(environment: [String: String]) throws -> [String] {
        guard let pane = environment[MachineServer.callerKey], !pane.isEmpty else {
            throw ZenFailure.app("Run zen agy inside a ZenTerm pane.")
        }
        let forwarded = arguments.first == "--" ? Array(arguments.dropFirst()) : arguments
        if Self.passesSettingsFlag(forwarded) {
            throw ZenFailure.app(
                #"zen agy passes --settings for command(zen). Run agy with your --settings and include "command(zen)" in permissions.allow."#
            )
        }
        let settings = try Self.encodedSettings()
        return ["--settings", settings] + forwarded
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

    private static let valueTakingFlags: Set<String> = [
        "add-dir", "agent", "conversation", "effort", "i", "input-format", "json-schema", "log-file", "mode",
        "model", "output-format", "p", "print", "print-timeout", "project", "prompt", "prompt-interactive", "r",
        "remote-agent", "resume",
    ]

    private static func passesSettingsFlag(_ arguments: [String]) -> Bool {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            guard argument != "--", argument != "-", argument.hasPrefix("-") else { return false }
            let trimmed = argument.hasPrefix("--") ? argument.dropFirst(2) : argument.dropFirst(1)
            let hasInlineValue = trimmed.contains("=")
            let name = String(trimmed.prefix { $0 != "=" })
            if name == "settings" { return true }
            index += !hasInlineValue && valueTakingFlags.contains(name) ? 2 : 1
        }
        return false
    }

    private static func encodedSettings() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Settings(permissions: .init(allow: ["command(zen)"])))
        return String(decoding: data, as: UTF8.self)
    }
}
