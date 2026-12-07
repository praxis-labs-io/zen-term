import ControlProtocol
import TerminalKit

extension ListResult {
    static func agentStatus(_ state: TerminalProgramStatus.State) -> AgentStatus {
        switch state {
        case .idle: return .idle
        case .working: return .working
        case .done: return .done
        case .blocked: return .blocked
        case .failed: return .error
        }
    }

    static func agentNeed(_ need: TerminalProgramStatus.Need) -> AgentNeed {
        switch need {
        case .permission: return .permission
        case .question: return .question
        case .auth: return .auth
        }
    }

    static func agentState(_ tone: AttentionTone) -> AgentState {
        switch tone {
        case .blocked, .done: return .waiting
        case .working: return .working
        case .idle: return .idle
        }
    }

    static func drawer(_ edge: DrawerEdge) -> Drawer {
        switch edge {
        case .bottom: return .bottom
        case .right: return .right
        }
    }
}
