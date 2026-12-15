import Foundation
import ServerKit

extension TerminalServer {
    /// Tells this app's server that the app takes control calls on `socket`, so zen in a pane on another machine
    /// reaches the app that shows that pane. Throws when the server cannot be reached.
    public nonisolated func registerApp(socket: String) async throws {
        try await connection.connect()
        try await connection.registerApp(socket: socket)
    }

    /// Why `sendMessage(_:to:)` did not deliver a message.
    public enum SendRefusal: Error, Equatable, Sendable {
        case blocked
    }

    /// Pastes `envelope` into the terminal at `address` and presses Enter, refusing when blocked on its user.
    public nonisolated func sendMessage(_ envelope: String, to address: String) async throws {
        var request = TerminalSendRequest(text: envelope, enter: true)
        request.caller = nil
        request.force = false
        request.queue = false
        try await connection.connect()
        do {
            _ = try await connection.send(request, to: address)
        } catch ServerError.refused(kind: "blocked", _, _) {
            throw SendRefusal.blocked
        }
    }
}
