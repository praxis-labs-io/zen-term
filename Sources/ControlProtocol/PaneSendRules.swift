#if canImport(ZenTermCore)
    internal import ZenTermCore
#endif

/// What a `pane.send` message is to the agent that receives it.
public enum PaneSendRules {
    /// Whether the message starts a turn: submitted, not empty and not a slash command.
    public static func startsTask(text: String, enter: Bool) -> Bool {
        #if canImport(ZenTermCore)
            paneSendStartsTask(text: text, enter: enter)
        #else
            enter && !text.isEmpty && !isSlashCommand(text)
        #endif
    }

    /// A wrapped slash command reaches the agent as a message and never runs.
    public static func isSlashCommand(_ text: String) -> Bool {
        #if canImport(ZenTermCore)
            paneSendIsSlashCommand(text: text)
        #else
            text.hasPrefix("/") && !text.contains(where: \.isNewline)
        #endif
    }

    /// The key, named as zen-server names keys, that sets the person's unsent draft aside so this message goes in,
    /// nil when the message is no task or the agent has no such key. `agent` is its program or its own name.
    public static func setAsideKey(text: String, enter: Bool, agent: String?) -> String? {
        #if canImport(ZenTermCore)
            paneSendSetAsideKey(text: text, enter: enter, agent: agent)
        #else
            guard startsTask(text: text, enter: enter), AgentKey.of(agent) == "claude" else { return nil }
            return claudeStash
        #endif
    }

    #if !canImport(ZenTermCore)
        // Claude Code's chat:stash sets the prompt's text aside, and its next submit puts it back.
        private static let claudeStash = "ctrl+s"
    #endif
}
