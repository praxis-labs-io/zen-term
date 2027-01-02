import AppLog
import Foundation
import ServerKit

extension TerminalServer {
    /// Tells the server listening at `socket` that a person quit the program `terminal` runs, and returns once it
    /// answered or after about `timeout`. Never starts or restarts a server. Logs a refusal or a missed answer.
    @concurrent
    public nonisolated static func tellUserQuit(
        _ terminal: String, socket: String, within timeout: TimeInterval
    ) async {
        do {
            _ = try ServerSocketCall.call("terminal.user_quit", ["terminal": terminal], socket: socket, within: timeout)
        } catch {
            Log.warning("could not tell \(terminal) the user quit: \(error.localizedDescription)", category: .server)
        }
    }
}
