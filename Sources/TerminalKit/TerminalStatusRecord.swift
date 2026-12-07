import Foundation
import ServerKit

/// A server terminal's program status, kept by the server whether or not a pane shows the terminal.
public struct TerminalStatusRecord: Equatable {
    /// Nil once the program cleared its report, or when it reported a state this app does not know.
    public var status: TerminalProgramStatus?
    /// How many turns the program has finished: each time its report left `working`.
    public var turn: UInt64

    public init(status: TerminalProgramStatus?, turn: UInt64) {
        self.status = status
        self.turn = turn
    }

    init(_ server: ServerProgramStatus) {
        self.init(status: server.report.flatMap(Self.status), turn: server.turn)
    }

    private static func status(_ report: ServerProgramStatus.Report) -> TerminalProgramStatus? {
        let state: TerminalProgramStatus.State
        switch report.state {
        case "idle": state = .idle
        case "working": state = .working
        case "done": state = .done
        case "blocked": state = .blocked(need(report.kind))
        case "error": state = .failed
        default: return nil
        }
        return TerminalProgramStatus(
            state: state, app: TerminalProgramStatus.displayable(report.app),
            message: TerminalProgramStatus.displayable(report.message),
            title: TerminalProgramStatus.displayable(report.title))
    }

    private static func need(_ kind: String?) -> TerminalProgramStatus.Need? {
        switch kind {
        case "permission": return .permission
        case "question": return .question
        case "auth": return .auth
        default: return nil
        }
    }
}
