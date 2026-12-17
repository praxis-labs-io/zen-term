import ArgumentParser
import Foundation

struct AgyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agy",
        abstract: "Launch Antigravity with access to this pane's ZenTerm sockets.",
        discussion: """
            Run inside a ZenTerm pane. Passes the permission rules in ~/.gemini/antigravity-cli/settings.json plus \
            command(zen) through --settings, for this session only, so Antigravity can run zen commands without \
            prompting. The file is never edited. Refuses to launch when the file exists and can't be read. \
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
        let settings = try Self.sessionSettings(environment: environment)
        return ["--settings", settings] + forwarded
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        try AgentLauncher.exec(
            "agy", displayName: "Antigravity", arguments: try launchArguments(environment: environment),
            environment: environment)
    }

    private struct Settings: Codable {
        struct Permissions: Codable {
            var allow: [String]?
            var ask: [String]?
            var deny: [String]?
        }

        var permissions: Permissions?
    }

    private static let valueTakingFlags: Set<String> = [
        "add-dir", "agent", "conversation", "effort", "i", "input-format", "json-schema", "log-file", "mode",
        "model", "output-format", "p", "print", "print-timeout", "project", "prompt", "prompt-interactive", "r",
        "resume",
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

    // Antigravity replaces each permission list named in --settings, so the user's own rules go in with zen's.
    private static func sessionSettings(environment: [String: String]) throws -> String {
        let zenRule = "command(zen)"
        var permissions = try userSettings(environment: environment).permissions ?? .init()
        let placed = (permissions.allow ?? []) + (permissions.ask ?? [])
        if !placed.contains(zenRule) { permissions.allow = (permissions.allow ?? []) + [zenRule] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(Settings(permissions: permissions)), as: UTF8.self)
    }

    private static func userSettings(environment: [String: String]) throws -> Settings {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let file = URL(fileURLWithPath: home).appendingPathComponent(".gemini/antigravity-cli/settings.json")
        do {
            return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return Settings()
        } catch is DecodingError {
            throw ZenFailure.app(
                "Couldn't read the permission rules in \(file.path). Fix its JSON, then run zen agy again.")
        } catch {
            throw ZenFailure.app("Couldn't read \(file.path): \(error.localizedDescription)")
        }
    }
}
