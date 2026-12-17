import AgentSetup
import ArgumentParser
import Foundation

struct SetupCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup", abstract: "Teach a coding agent to use zen.",
        subcommands: [Claude.self, Codex.self, PiAgent.self, Agy.self])

    struct Options: ParsableArguments {
        @Flag(help: "Remove what setup installed instead.")
        var remove = false

        @Flag(help: "Install only missing or outdated integrations. Skip edited, newer, and current integrations.")
        var keepEdits = false

        func validate() throws {
            if remove && keepEdits {
                throw ValidationError("Use --keep-edits for installation only.")
            }
        }
    }

    struct Claude: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen skill and session hook for Claude Code, and print what changed.",
            discussion: """
                Writes skills/zen/SKILL.md and hooks/zenterm-context.sh in $CLAUDE_CONFIG_DIR, or ~/.claude \
                when it is unset, and adds the hook under hooks.SessionStart in settings.json. Every other \
                entry in settings.json stays. ZenTerm updates both when Claude starts after an app update, \
                and asks first when either has edits. This command replaces them without asking.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.claude
    }

    struct Codex: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen skill and session hook for Codex.",
            discussion: """
                Installs skills/zen/SKILL.md and registers a SessionStart hook in hooks.json in \
                $CODEX_HOME (default ~/.codex). Open /hooks in Codex to review and trust the hook. \
                This command replaces an unedited copy from any ZenTerm build, and refuses when a file has edits.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.codex
    }

    struct PiAgent: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            commandName: "pi",
            abstract: "Install or update the zen skill and extension for Pi, and print what changed.",
            discussion: """
                Writes skills/zen/SKILL.md and extensions/zenterm.js in $PI_CODING_AGENT_DIR, or ~/.pi/agent \
                when it is unset. ZenTerm updates both when Pi starts after an app update, and asks first when \
                either has edits. This command replaces them without asking.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.pi
    }

    struct Agy: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen plugin for Antigravity.",
            discussion: """
                Installs the zen skill and SessionStart hook in ~/.gemini/config/plugins/zen.
                This command replaces an unedited copy from any ZenTerm build, and refuses when a file has edits.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.agy
    }
}

protocol AgentSetupCommand: ParsableCommand {
    static var agent: ManagedAgent { get }
    var options: SetupCommands.Options { get }
}

extension AgentSetupCommand {
    func run() throws {
        let lines = try changes(
            environment: ProcessInfo.processInfo.environment, files: BundledAgentFiles.bundled(for: Self.agent))
        for line in lines { print(line) }
    }

    func changes(environment: [String: String], files: BundledAgentFiles?) throws(ZenFailure) -> [String] {
        let agent = Self.agent
        guard let files else {
            let item = agent == .claude ? "skill" : "\(agent.displayName) setup"
            throw .app(
                "zen can't find the \(item) it ships with. Run the zen inside ZenTerm, at "
                    + "ZenTerm.app/Contents/MacOS/zen.")
        }
        let setup = AgentSetup(agent, files: files, environment: environment)
        do {
            if options.remove {
                let changes = try setup.remove()
                return changes.isEmpty ? ["Nothing to remove: zen isn't set up for \(agent.displayName)."] : changes
            }
            if options.keepEdits, let reason = try setup.startupState(preservingLinks: true).skipReason(for: agent) {
                return ["Skipped \(agent.displayName) setup: \(reason)"]
            }
            let changes = try setup.install(
                preservingLegacySkill: options.keepEdits, replacingAnyBuild: !options.keepEdits)
            let result = changes.isEmpty ? ["Nothing to change: zen is set up for \(agent.displayName)."] : changes
            if agent == .codex {
                return result + ["In Codex, open /hooks to review and trust the ZenTerm session hook."]
            }
            return result
        } catch {
            throw .app(error.message)
        }
    }
}

extension AgentSetupState {
    fileprivate func skipReason(for agent: ManagedAgent) -> String? {
        switch self {
        case .notInstalled, .outdated: nil
        case .edited: "edited. Files or hook settings differ from the shipped integration."
        case .newer:
            "newer. A newer ZenTerm build installed this integration. "
                + "Run `zen setup \(agent.rawValue)` to replace it."
        case .current: "current. The installed integration matches this build."
        }
    }
}
