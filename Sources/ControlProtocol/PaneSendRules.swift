import ControlProtocol

// What a pane.send message is to the agent that receives it.
enum PaneSendRules {
    static func startsTask(_ args: ControlArgs) -> Bool {
        guard args.enter == true, let text = args.text else { return false }
        return !text.isEmpty && !isSlashCommand(text)
    }

    static func setsDraftAside(_ args: ControlArgs, agentHasStash: Bool) -> Bool { agentHasStash && startsTask(args) }

    // A wrapped slash command reaches the agent as a message and never runs.
    static func isSlashCommand(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.contains(where: \.isNewline)
    }
}
