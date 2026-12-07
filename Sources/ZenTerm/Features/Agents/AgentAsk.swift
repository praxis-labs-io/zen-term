import TerminalKit

// What an agent's ask says to the person when the agent's own report carries no message.
enum AgentAsk {
    static let blockedWords = "Waiting for your approval."

    static func words(_ status: TerminalProgramStatus) -> String? {
        switch status.state {
        case .failed: return "Stopped with an error."
        case .blocked(.question): return "Waiting for your answer."
        case .blocked(.auth): return "Waiting for you to sign in."
        case .blocked, .idle, .working, .done: return nil
        }
    }
}
