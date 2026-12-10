import Foundation
import TerminalKit

// How a finished command ended, as its notice words it and as a crash is told from a stop.
enum CommandResultMessage {
    // A shell reports a signal death as 128+n. SIGINT and SIGTERM are someone stopping the agent, not it failing.
    private static let deliberateStopCodes: Set<Int> = [130, 143]

    static func text(for result: TerminalCommandResult) -> String {
        let elapsed = elapsedDescription(result.duration)
        guard let code = result.exitCode, code != 0 else { return "Finished in \(elapsed)." }
        if deliberateStopCodes.contains(code) { return "Stopped after \(elapsed)." }
        return "Exited \(code) after \(elapsed)."
    }

    static func isCrash(_ result: TerminalCommandResult) -> Bool {
        result.exitCode.map { $0 != 0 && !deliberateStopCodes.contains($0) } ?? false
    }

    private static func elapsedDescription(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded()))
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        if hours > 0 { return "\(hours)h \(minutes)m \(remainder)s" }
        if minutes > 0 { return "\(minutes)m \(remainder)s" }
        return "\(remainder)s"
    }
}
