import Foundation
import ServerKit

/// A machine the server added, and whether its server can be reached.
public struct Machine: Equatable, Sendable {
    public enum State: String, Sendable {
        case connecting, connected, unreachable
        case needsLogin = "needs_login"
        case needsUpdate = "needs_update"

        /// Offline until the machine reports connected again, as `ServerMachine.offlineStates` says.
        public var isOffline: Bool { ServerMachine.offlineStates.contains(rawValue) }
    }

    /// Its server's permanent id, which a rename keeps.
    public let id: String
    /// What this machine's server calls it: `air` in `air/t7`.
    public let name: String
    public let state: State
    /// How it is reached: an ssh target, or a command that runs a shell line there.
    public let target: String
    /// The commit its server was built from when last seen; nil when it names none.
    public let build: String?
    /// What its own server reports of it, each nil from a server too old to say.
    public let facts: MachineFacts

    public init(
        id: String, name: String, state: State, target: String = "", build: String? = nil,
        facts: MachineFacts = MachineFacts(home: nil, shell: nil, integration: nil)
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.target = target
        self.build = build
        self.facts = facts
    }

    // A state this app does not know reads as unreachable, so the machine still shows and is not used.
    init(_ server: ServerMachine) {
        self.init(
            id: server.id, name: server.name, state: State(rawValue: server.state) ?? .unreachable,
            target: server.target, build: server.build,
            facts: MachineFacts(
                home: server.facts.home, shell: server.facts.shell, integration: server.facts.integration,
                bin: server.facts.bin, configuredShell: server.facts.configuredShell, os: server.facts.os))
    }

    /// True for a machine that reports an operating system ZenTerm has no app for, so only added Macs show its panes.
    public var runsNoApp: Bool { facts.os.map { $0 != "macos" } ?? false }
}
