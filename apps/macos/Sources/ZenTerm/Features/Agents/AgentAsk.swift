import TerminalKit
import ZenTermCore

// What an asking agent waits for, in the words its card, banner, notification and menu bar row show.
enum AgentAsk {
    static func message(_ status: TerminalProgramStatus?, title: String = "") -> String {
        status?.message ?? status.flatMap { reason($0) } ?? AgentRules.codexAsk(fromTitle: title)
            ?? noticeAgentMessage(message: .approval)
    }

    private static func reason(_ status: TerminalProgramStatus) -> String? {
        switch status.state {
        case .failed: return noticeAgentMessage(message: .failed)
        case .blocked(.question): return noticeAgentMessage(message: .answer)
        case .blocked(.auth): return noticeAgentMessage(message: .signIn)
        case .blocked, .idle, .working, .done: return nil
        }
    }
}
