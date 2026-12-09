import ControlProtocol
import TerminalKit

extension ListResult {
    static func process(of surface: TerminalSurface) -> Process? {
        guard let foreground = surface.foreground else { return nil }
        let program = foreground.argv.first.flatMap(ProcessArguments.programName(from:)) ?? foreground.name
        return program.isEmpty ? nil : Process(pid: foreground.pid, program: program)
    }

    static func agent(name: String?, state: AgentState, report: TerminalProgramStatus?) -> Agent {
        guard let report else { return Agent(name: name, state: state) }
        var kind: AgentNeed?
        if case .blocked(let need) = report.state { kind = need.map(agentNeed) }
        return Agent(
            name: name, state: state, status: agentStatus(report.state), kind: kind, msg: report.message,
            title: report.title)
    }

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
