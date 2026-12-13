import ArgumentParser
import Foundation

struct AgyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agy",
        abstract: "Launch Antigravity with access to this pane's ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Passes an invocation-only --settings permission rule (command(zen)) \
            so Antigravity can run zen commands without prompting or editing ~/.gemini/antigravity-cli/settings.json. \
            Programs launched in ZenTerm panes run with the pane shell's permissions; other Antigravity commands \
            stay in its sandbox. Arguments pass through to agy, except --settings.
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
        let forwarded = AgentLauncher.forwardedArguments(arguments)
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

    private static func passesSettingsFlag(_ arguments: [String]) -> Bool {
        for argument in arguments {
            if argument == "--" { return false }
            if argument == "--settings" || argument == "-settings"
                || argument.hasPrefix("--settings=") || argument.hasPrefix("-settings=")
            {
                return true
            }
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
