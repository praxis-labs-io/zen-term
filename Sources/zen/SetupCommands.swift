import AgentSetup
import ArgumentParser
import Foundation

struct SetupCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup", abstract: "Teach a coding agent to use zen.",
        subcommands: [Claude.self, Codex.self, PiAgent.self])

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

    struct Claude: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen skill and session hook for Claude Code, and print what changed.",
            discussion: """
                Writes skills/zen/SKILL.md and hooks/zenterm-context.sh in $CLAUDE_CONFIG_DIR, or ~/.claude \
                when it is unset, and adds the hook under hooks.SessionStart in settings.json. Every other \
                entry in settings.json stays. ZenTerm updates both when Claude starts after an app update, \
                and asks first when either has edits. Use --keep-edits to preserve edited integrations.
                """)

        @OptionGroup var options: Options

        func run() throws {
            let lines = try changes(
                environment: ProcessInfo.processInfo.environment, files: ClaudeSetupFiles.bundled())
            for line in lines { print(line) }
        }

        func changes(environment: [String: String], files: ClaudeSetupFiles?) throws(ZenFailure) -> [String] {
            guard let files else {
                throw .app(
                    "zen can't find the skill it ships with. Run the zen inside ZenTerm, at "
                        + "ZenTerm.app/Contents/MacOS/zen.")
            }
            let setup = ClaudeSetup(configRoot: ClaudeSetup.configRoot(environment: environment), files: files)
            do {
                if options.remove {
                    let removed = try setup.remove()
                    return removed.isEmpty ? ["Nothing to remove: zen isn't set up for Claude Code."] : removed
                }
                if options.keepEdits, let reason = try setup.state().skipReason {
                    return ["Skipped Claude Code setup: \(reason)"]
                }
                let changed = try setup.install()
                return changed.isEmpty ? ["Nothing to change: zen is set up for Claude Code."] : changed
            } catch {
                throw .app(error.message)
            }
        }
    }

    struct Codex: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install or update the zen skill and session hook for Codex.",
            discussion: """
                Installs skills/zen/SKILL.md and registers a SessionStart hook in hooks.json in \
                $CODEX_HOME (default ~/.codex). Open /hooks in Codex to review and trust the hook.
                """)

        @OptionGroup var options: Options

        func run() throws {
            let lines = try changes(
                environment: ProcessInfo.processInfo.environment, files: SessionHookFiles.bundledCodex())
            for line in lines { print(line) }
        }

        func changes(environment: [String: String], files: SessionHookFiles?) throws(ZenFailure) -> [String] {
            guard let files else {
                throw .app(
                    "zen can't find the Codex setup it ships with. Run the zen inside ZenTerm, at "
                        + "ZenTerm.app/Contents/MacOS/zen.")
            }
            let setup = SessionHookSetup.codex(environment: environment, files: files)
            do {
                if options.remove {
                    let removed = try setup.remove()
                    return removed.isEmpty ? ["Nothing to remove: zen isn't set up for Codex."] : removed
                }
                if options.keepEdits, let reason = try setup.state(includingUnregisteredFiles: true).skipReason {
                    return ["Skipped Codex setup: \(reason)"]
                }
                let changed = try setup.install()
                let result = changed.isEmpty ? ["Nothing to change: zen is set up for Codex."] : changed
                return result + ["In Codex, open /hooks to review and trust the ZenTerm session hook."]
            } catch {
                throw .app(error.message)
            }
        }
    }

    struct PiAgent: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "pi",
            abstract: "Install or update the zen skill and extension for Pi, and print what changed.",
            discussion: """
                Writes skills/zen/SKILL.md and extensions/zenterm.js in $PI_CODING_AGENT_DIR, or ~/.pi/agent \
                when it is unset. ZenTerm updates both when Pi starts after an app update, and asks first when \
                either has edits. Use --keep-edits to preserve edited integrations.
                """)

        @OptionGroup var options: Options

        func run() throws {
            let lines = try changes(
                environment: ProcessInfo.processInfo.environment, files: PiSetupFiles.bundled())
            for line in lines { print(line) }
        }

        func changes(environment: [String: String], files: PiSetupFiles?) throws(ZenFailure) -> [String] {
            guard let files else {
                throw .app(
                    "zen can't find the Pi setup it ships with. Run the zen inside ZenTerm, at "
                        + "ZenTerm.app/Contents/MacOS/zen.")
            }
            let setup = PiSetup(configRoot: PiSetup.configRoot(environment: environment), files: files)
            do {
                if options.remove {
                    let removed = try setup.remove()
                    return removed.isEmpty ? ["Nothing to remove: zen isn't set up for Pi."] : removed
                }
                if options.keepEdits, let reason = try setup.state().skipReason {
                    return ["Skipped Pi setup: \(reason)"]
                }
                let changed = try setup.install()
                return changed.isEmpty ? ["Nothing to change: zen is set up for Pi."] : changed
            } catch {
                throw .app(error.message)
            }
        }
    }
}
