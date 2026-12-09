import ControlProtocol
import TerminalKit

// One move of an agent's reported status, and what it means for its turn, its asks and its parent.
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

    var leavesBlock: Bool {
        guard case .blocked = previous?.state else { return false }
        if case .blocked = status?.state { return false }
        return true
    }

    // Entering `blocked` is its own note, so a helper that stops to ask sends one note, not two.
    var helperChange: HelperNote.Change? {
        if case .blocked(let need) = status?.state {
            if case .blocked = previous?.state { return nil }
            return .blocked(need.map(ListResult.agentNeed))
        }
        if case .blocked = previous?.state, status?.state == .working { return .resumed }
        guard previous?.state == .working, status?.state != .working else { return nil }
        return .stopped(status.map { ListResult.agentStatus($0.state) })
    }

    private static func asks(_ status: TerminalProgramStatus) -> Bool {
        switch status.state {
        case .blocked, .failed: return true
        case .idle, .working, .done: return false
        }
    }
}
