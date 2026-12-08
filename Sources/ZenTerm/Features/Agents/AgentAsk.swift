import TerminalKit

// What an asking agent waits for, in the words its card, banner, notification and menu bar row show.
enum AgentAsk {
    static func message(_ status: TerminalProgramStatus?, title: String = "") -> String {
        status?.message ?? status.flatMap { reason($0) } ?? AgentRules.codexAsk(fromTitle: title) ?? fallback
    }

    private static let fallback = "Waiting for your approval."

    private static func reason(_ status: TerminalProgramStatus) -> String? {
        switch status.state {
        case .failed: return "Stopped with an error."
        case .blocked(.question): return "Waiting for your answer."
        case .blocked(.auth): return "Waiting for you to sign in."
        case .blocked, .idle, .working, .done: return nil
        }
    }
}
