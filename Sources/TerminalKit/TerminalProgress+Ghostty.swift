internal import GhosttyKit

extension TerminalProgress {
    init?(_ report: ghostty_action_progress_report_s) {
        let fraction = report.progress >= 0 ? Double(report.progress) / 100.0 : nil
        switch report.state {
        case GHOSTTY_PROGRESS_STATE_REMOVE: return nil
        case GHOSTTY_PROGRESS_STATE_SET: self.init(state: .running, fraction: fraction)
        case GHOSTTY_PROGRESS_STATE_ERROR: self.init(state: .error, fraction: fraction)
        case GHOSTTY_PROGRESS_STATE_PAUSE: self.init(state: .paused, fraction: fraction)
        default: self.init(state: .indeterminate)
        }
    }
}
