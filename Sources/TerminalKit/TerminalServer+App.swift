import Foundation
import ServerKit

extension TerminalServer {
    /// Tells this app's server that the app takes control calls on `socket`, so zen in a pane on another machine
    /// reaches the app that shows that pane. Throws when the server cannot be reached.
    public nonisolated func registerApp(socket: String) async throws {
        try await connection.connect()
        try await connection.registerApp(socket: socket)
    }
}
