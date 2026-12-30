internal import ZenTermCore

/// What a `pane.send` message is to the agent that receives it.
public enum PaneSendRules {
    /// Whether the message starts a turn: submitted, not empty and not a slash command.
    public static func startsTask(text: String, enter: Bool) -> Bool {
        paneSendStartsTask(text: text, enter: enter)
    }

    /// A wrapped slash command reaches the agent as a message and never runs.
    public static func isSlashCommand(_ text: String) -> Bool {
        paneSendIsSlashCommand(text: text)
    }

    /// The key, named as zen-server names keys, that sets the person's unsent draft aside so this message goes in,
    /// nil when the message is no task or the agent has no such key. `agent` is its program or its own name.
    public static func setAsideKey(text: String, enter: Bool, agent: String?) -> String? {
        paneSendSetAsideKey(text: text, enter: enter, agent: agent)
    }
}
