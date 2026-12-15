import Foundation
import ServerKit

extension TerminalServer {
    /// Tells this app's server that the app takes control calls on `socket`, so zen in a pane on another machine
    /// reaches the app that shows that pane. Throws when the server cannot be reached.
    public nonisolated func registerApp(socket: String) async throws {
        try await connection.connect()
        try await connection.registerApp(socket: socket)
    }

    /// Why `sendMessage(_:to:setAside:expectedPID:)` did not deliver a message.
    public enum SendRefusal: Error, Equatable, Sendable {
        case blocked
        case atShell
    }

    /// Queues `envelope` into the live non-shell terminal at `address` and presses Enter, refusing when blocked on its
    /// user or when the foreground process is a shell or no longer matches `expectedPID`.
    public nonisolated func sendMessage(
        _ envelope: String, to address: String, setAside: String? = nil, expectedPID: pid_t? = nil
    ) async throws {
        try await connection.connect()
        let live = try await connection.terminal(address)
        guard live.isBusy else { throw SendRefusal.atShell }
        if let expectedPID, live.foreground?.pid != expectedPID { throw SendRefusal.atShell }
        var request = TerminalSendRequest(text: envelope, enter: true)
        request.caller = nil
        request.force = false
        request.queue = true
        request.setAside = setAside
        do {
            _ = try await connection.send(request, to: address)
        } catch ServerError.refused(kind: "blocked", _, _) {
            throw SendRefusal.blocked
        }
    }
}
