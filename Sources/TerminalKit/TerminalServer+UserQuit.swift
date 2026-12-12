import AppLog
import Foundation
import ServerKit

extension TerminalServer {
    /// Tells `session`'s server through `executable` that a person quit the program `terminal` runs, and returns once
    /// the server answered or after `timeout`. Never starts or restarts that server: it may run another build. Logs a
    /// refusal or a missed answer.
    public static func tellUserQuit(
        _ terminal: String, executable: URL, session: String?, environment: [String: String],
        within timeout: TimeInterval
    ) async {
        let connection = ServerConnection(
            endpoint: ServerEndpoint(executable: executable, session: session, environment: environment),
            restartsServer: false)
        let failure: String? = await withCheckedContinuation { told in
            var isDone = false
            func finish(_ failure: String?) {
                guard !isDone else { return }
                isDone = true
                told.resume(returning: failure)
            }
            Task {
                do {
                    try await connection.connect()
                    _ = try await connection.userQuit(terminal)
                    finish(nil)
                } catch {
                    finish("\(error)")
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                finish("no answer within \(Int(timeout * 1000)) ms")
            }
        }
        connection.close()
        if let failure { Log.warning("could not tell \(terminal) the user quit: \(failure)", category: .server) }
    }
}
