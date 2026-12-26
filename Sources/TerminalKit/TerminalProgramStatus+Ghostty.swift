import Foundation
internal import GhosttyKit

extension TerminalProgramStatus {
    init?(_ report: ghostty_action_program_status_s) {
        let state: State
        switch report.state {
        case GHOSTTY_PROGRAM_STATUS_STATE_IDLE: state = .idle
        case GHOSTTY_PROGRAM_STATUS_STATE_WORKING: state = .working
        case GHOSTTY_PROGRAM_STATUS_STATE_DONE: state = .done
        case GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED: state = .blocked(Self.need(report.kind))
        case GHOSTTY_PROGRAM_STATUS_STATE_ERROR: state = .failed
        default: return nil
        }
        self.init(
            state: state, app: Self.displayable(report.app), message: Self.displayable(report.msg),
            title: Self.displayable(report.title))
    }

    private static func need(_ kind: ghostty_action_program_status_kind_e) -> Need? {
        switch kind {
        case GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION: return .permission
        case GHOSTTY_PROGRAM_STATUS_KIND_QUESTION: return .question
        case GHOSTTY_PROGRAM_STATUS_KIND_AUTH: return .auth
        default: return nil
        }
    }

    private static func displayable(_ cString: UnsafePointer<CChar>?) -> String? {
        guard let cString else { return nil }
        return displayable(String(decoding: Data(bytes: cString, count: strlen(cString)), as: UTF8.self))
    }
}
