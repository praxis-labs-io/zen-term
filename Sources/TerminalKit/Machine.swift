import Foundation
import ServerKit

/// A machine the server added, and whether its server can be reached.
public struct Machine: Equatable, Sendable {
    public enum State: String, Sendable {
        case connecting, connected, unreachable
        case needsLogin = "needs_login"
        case needsUpdate = "needs_update"
    }

    /// Its server's permanent id, which a rename keeps.
    public let id: String
    /// What this machine's server calls it: `air` in `air/t7`.
    public let name: String
    public let state: State

    public init(id: String, name: String, state: State) {
        self.id = id
        self.name = name
        self.state = state
    }

    // A state this app does not know reads as unreachable, so the machine still shows and is not used.
    init(_ server: ServerMachine) {
        self.init(id: server.id, name: server.name, state: State(rawValue: server.state) ?? .unreachable)
    }
}
