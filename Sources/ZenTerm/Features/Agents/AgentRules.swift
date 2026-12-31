import ControlProtocol
import Foundation
import TerminalKit

enum AgentRules {
    static func rules(for agentName: String?) -> [AgentStateRule] {
        switch AgentKey.of(agentName) {
        case "codex": codex
        case "gemini": gemini
        default: progressOnly
        }
    }

    static func agentName(matching title: String, for agent: AgentRoster.Agent? = nil) -> String? {
        guard agent?.name == nil, agent?.hasExited != true else { return nil }
        return identifiers.first { $0.match.matches(title) }?.name
    }

    private static let identifiers: [(name: String, match: RuleMatcher)] = [
        (
            "codex",
            .any([
                .regex("^codex$"),
                .regex(codexPrompt),
                .regex(codexWorkingTitle),
            ])
        ),
        ("claude", .regex(claudeLaunchTitle)),
        ("gemini", .regex(#"^(?:◇ +Ready|✦ +.+|⏲ +Working…|✋ +Action Required|Gemini CLI) \(.+\) *$"#)),
    ]

    // Claude's later titles carry only the tool name, so the one that names it is the one it opens with.
    private static let claudeLaunchTitle = "^[✳◐◑◒◓] Claude Code$"

    // Older Claude and pi's spinner extension also lead with a braille frame; only Codex follows it with `task | cwd`.
    private static let codexWorkingTitle = "^[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏] .* \\| "

    // The prompt blinks between `[ ! ]` and `[ . ]`, and a task's own words can say "Action Required".
    private static let codexPrompt = #"^\[ [!.] \] Action Required"#

    enum NotificationKind: Equatable {
        case stateless, ask, idlePrompt
    }

    // An OSC 7501 report owns its agent's state, and Claude's notification trails that report by seconds.
    static func notificationKind(body: String, agentName: String?, reportsStatus: Bool) -> NotificationKind {
        let agent = AgentKey.of(agentName)
        if statelessNotifiers.contains(agent ?? "") || reportsStatus { return .stateless }
        if agent == "claude", claudeIdlePrompt.matches(body) { return .idlePrompt }
        return .ask
    }

    // Codex posts before its title says what it wants, so its title rules own its state.
    private static let statelessNotifiers: Set<String> = ["codex"]

    // Claude's idle prompt lands a minute after its progress already closed the turn.
    private static let claudeIdlePrompt: RuleMatcher = .contains("is waiting for your input")

    static let clearedProgress = "4;0"

    static func progressRegion(_ progress: TerminalProgress?) -> String {
        guard let progress else { return clearedProgress }
        switch progress.state {
        case .running: return "4;1;\(Int(((progress.fraction ?? 0) * 100).rounded()))"
        case .error: return "4;2"
        case .indeterminate: return "4;3"
        case .paused: return "4;4"
        }
    }

    // Codex emits no OSC 9;4 at all, so its title is the whole signal.
    private static let codex: [AgentStateRule] = [
        AgentStateRule(
            id: "codex_title_blocked", state: .blocked, priority: 1_100, region: .oscTitle,
            match: .regex(codexPrompt)),
        AgentStateRule(
            id: "codex_title_working", state: .working, priority: 1_050, region: .oscTitle,
            match: .regex("(?:^| )[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏](?: |$)")),
    ]

    private static let gemini: [AgentStateRule] =
        [
            AgentStateRule(
                id: "gemini_title_blocked", state: .blocked, priority: 2_100, region: .oscTitle,
                match: .regex("^✋")),
            AgentStateRule(
                id: "gemini_title_working", state: .working, priority: 2_050, region: .oscTitle,
                match: .regex("^[✦⏲]")),
            AgentStateRule(
                id: "gemini_title_idle", state: .idle, priority: 1_250, region: .oscTitle,
                match: .regex("^◇")),
        ] + progressOnly

    // Without OSC 7501 Claude's title flickers to idle mid-turn while progress holds working, so progress is its state.
    private static let progressOnly: [AgentStateRule] = [
        AgentStateRule(
            id: "progress_working", state: .working, priority: 1_100, region: .oscProgress,
            match: .regex("^4;3")),
        AgentStateRule(
            id: "progress_idle", state: .idle, priority: 250, region: .oscProgress,
            match: .regex("^4;0")),
    ]

    // Claude's title tail is the live tool name, which is the nearest it has to the prose Codex sends.
    static func message(fromTitle title: String, agentName: String?) -> String? {
        guard AgentKey.of(agentName) == "claude", let glyph = title.first, claudeWorkingGlyphs.contains(glyph)
        else { return nil }
        let trimmed = title.dropFirst().trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    // Claude asks under a `✳` title and puts its spinner back the moment it is answered.
    static func isClaudeResuming(from previous: String, to title: String, agentName: String?) -> Bool {
        guard AgentKey.of(agentName) == "claude", let glyph = title.first else { return false }
        return previous.first == "✳" && claudeWorkingGlyphs.contains(glyph)
    }

    static func codexAsk(fromTitle title: String) -> String? {
        guard RulePatterns.matches(codexPrompt, title) else { return nil }
        let parts = title.components(separatedBy: " | ")
        let ask = parts.dropFirst().dropLast().joined(separator: " | ").trimmingCharacters(in: .whitespaces)
        return ask.isEmpty ? nil : ask
    }

    // These agents title their pane with their task before any OSC 7501 report; zenterm-core's `reported_task` reads every reporting one.
    static func taskTitle(fromPane title: String, agentName: String?) -> String? {
        let task: String
        switch AgentKey.of(agentName) ?? agentName?.lowercased() {
        case "claude", "agy", "antigravity": task = title
        case "codex":
            task =
                codexAsk(fromTitle: title) ?? title.components(separatedBy: " | ").dropLast().joined(separator: " | ")
        default: return nil
        }
        var words = task.split(whereSeparator: \.isWhitespace)
        while let first = words.first, !isWord(first) { words.removeFirst() }
        while let last = words.last, !isWord(last) { words.removeLast() }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static func isWord(_ token: Substring) -> Bool {
        token.contains { $0.isLetter || $0.isNumber }
    }

    // `✳` is left out: it heads the idle title Claude flickers to mid-turn, whose tail is only "Claude Code".
    private static let claudeWorkingGlyphs: Set<Character> = ["◐", "◑", "◒", "◓"]
}
