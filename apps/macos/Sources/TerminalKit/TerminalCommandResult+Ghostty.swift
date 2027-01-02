import Foundation
internal import GhosttyKit

extension TerminalCommandResult {
    init(_ finished: ghostty_action_command_finished_s) {
        self.init(
            exitCode: finished.exit_code < 0 ? nil : Int(finished.exit_code),
            duration: TimeInterval(finished.duration) / 1_000_000_000)
    }
}
