import AgentSetup
import ArgumentParser
import Foundation

struct SetupCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup", abstract: "Teach a coding agent to use zen.",
        subcommands: [Claude.self, PiAgent.self, Agy.self])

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
            abstract: "Install or update the zen skills and hooks for Claude Code, and print what changed.",
            discussion: """
                Writes skills/zen/SKILL.md, skills/zen-learn/SKILL.md, hooks/zenterm-context.sh and \
                hooks/zenterm-prompt.sh in $CLAUDE_CONFIG_DIR, or ~/.claude when it is unset, and adds the \
                hooks under hooks.SessionStart and hooks.UserPromptSubmit in settings.json. Every other entry \
                in settings.json stays. ZenTerm updates them when Claude starts after an app update, and asks \
                first when one has edits. This command replaces them without asking.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.claude
    }

    struct PiAgent: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            commandName: "pi",
            abstract: "Install or update the zen extension for Pi, and print what changed.",
            discussion: """
                Writes extensions/zenterm.js in $PI_CODING_AGENT_DIR, or ~/.pi/agent when it is unset, and \
                removes the skills/zen/SKILL.md an earlier ZenTerm installed. ZenTerm updates the extension when \
                Pi starts after an app update, and asks first when it has edits. This command replaces it \
                without asking. It keeps a skill that has edits or is a link, and says so.
                """)

        @OptionGroup var options: Options

        static let agent = ManagedAgent.pi
    }

    struct Agy: AgentSetupCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen plugin for Antigravity.",
            discussion: """
                Installs the zen skills and SessionStart hook in ~/.gemini/config/plugins/zen.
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
                if changes.isEmpty { return ["Nothing to remove: zen isn't set up for \(agent.displayName)."] }
                return changes + reloadNotice + keptSkillNotice(try setup.keptSkill())
            }
            if options.keepEdits, let reason = try setup.startupState(preservingLinks: true).skipReason(for: agent) {
                return ["Skipped \(agent.displayName) setup: \(reason)"] + keptSkillNotice(try setup.keptSkill())
            }
            let changes = try setup.install(replacingAnyBuild: !options.keepEdits)
            let lines =
                changes.isEmpty
                ? ["Nothing to change: zen is set up for \(agent.displayName)."] : changes + reloadNotice
            return lines + keptSkillNotice(try setup.keptSkill())
        } catch {
            throw .app(error.message)
        }
    }

    private var reloadNotice: [String] {
        Self.agent == .pi ? ["Run /reload in each open Pi session to apply this."] : []
    }

    private func keptSkillNotice(_ url: URL?) -> [String] {
        guard let url else { return [] }
        return [
            "Kept the skill at \(url.path): it has edits, is a link or came from another build. "
                + "Pi loads it until you move it aside."
        ]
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
        case .conflict: "conflict. The extension matches this build, and an unrecognized zen skill is beside it."
        case .current: "current. The installed integration matches this build."
        }
    }
}
