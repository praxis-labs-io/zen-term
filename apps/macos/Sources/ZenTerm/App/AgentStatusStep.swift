import ControlProtocol
import TerminalKit

// One move of an agent's reported status, and what it means for its turn and its asks.
struct AgentStatusStep {
    let previous: TerminalProgramStatus?
    let status: TerminalProgramStatus?

    // A new ask while it already asked raises it again.
    var asksAgain: Bool {
        guard let previous, let status else { return false }
        return Self.asks(previous) && Self.asks(status) && previous != status
    }

    // Leaving a block resumes the turn the agent was in, so only a start from rest begins a new one.
    var startsTurn: Bool {
        guard status?.state == .working else { return false }
        switch previous?.state {
        case nil, .idle, .done, .failed: return true
        case .working, .blocked: return false
        }
    }

    private static func asks(_ status: TerminalProgramStatus) -> Bool {
        switch status.state {
        case .blocked, .failed: return true
        case .idle, .working, .done: return false
        }
    }
}
