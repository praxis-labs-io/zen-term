/// What a `pane.send` message is to the agent that receives it.
public enum PaneSendRules {
    /// Whether the message starts a turn: submitted, not empty and not a slash command.
    public static func startsTask(text: String, enter: Bool) -> Bool {
        enter && !text.isEmpty && !isSlashCommand(text)
    }

    /// A wrapped slash command reaches the agent as a message and never runs.
    public static func isSlashCommand(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.contains(where: \.isNewline)
    }

    /// The key, named as zen-server names keys, that sets the person's unsent draft aside so this message goes in,
    /// nil when the message is no task or the agent has no such key. `agent` is its program or its own name.
    public static func setAsideKey(text: String, enter: Bool, agent: String?) -> String? {
        guard startsTask(text: text, enter: enter), agent?.lowercased().contains("claude") == true else { return nil }
        return claudeStash
    }

    // Claude Code's chat:stash sets the prompt's text aside, and its next submit puts it back.
    private static let claudeStash = "ctrl+s"
}
