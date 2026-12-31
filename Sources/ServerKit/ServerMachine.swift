import Foundation

/// A machine this server added, as its `machine.list` entry and its `machine` events give it.
public struct ServerMachine: Sendable, Equatable {
    /// The other core's permanent id, which a rename keeps.
    public let id: String
    /// What this server calls it: `air` in `air/t7`.
    public let name: String
    /// Its line's state: connecting, connected, needs_login, needs_update or unreachable.
    public let state: String
    /// The states in which its server can't be reached until it reports connected again. Connecting is not one: a
    /// dropped line redials in under a second.
    public static let offlineStates: Set<String> = ["unreachable", "needs_login", "needs_update"]
    /// How it is reached: an ssh target, or a command that runs a shell line there.
    public let target: String
    /// The commit its server was built from when last seen; nil when it names none.
    public let build: String?
    /// What its own core reports of it, each nil from a core too old to say.
    public let facts: ServerMachineFacts

    public init(
        id: String, name: String, state: String, target: String = "", build: String? = nil,
        facts: ServerMachineFacts = ServerMachineFacts(home: nil, shell: nil, integration: nil)
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.target = target
        self.build = build
        self.facts = facts
    }

    init?(json: Any?) {
        guard let fields = json as? [String: Any], let id = fields["id"] as? String,
            let name = fields["name"] as? String, let state = fields["state"] as? String
        else { return nil }
        self.init(
            id: id, name: name, state: state, target: fields["target"] as? String ?? "",
            build: fields["build"] as? String, facts: ServerMachineFacts(json: fields))
    }

    package static func list(_ json: Any?) -> [ServerMachine] {
        (json as? [Any] ?? []).compactMap(ServerMachine.init(json:))
    }
}
