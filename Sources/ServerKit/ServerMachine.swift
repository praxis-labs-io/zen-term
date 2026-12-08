import Foundation

/// A machine this server added, as its `machine.list` entry and its `machine` events give it.
public struct ServerMachine: Sendable, Equatable {
    /// The other core's permanent id, which a rename keeps.
    public let id: String
    /// What this server calls it: `air` in `air/t7`.
    public let name: String
    /// Its line's state: connecting, connected, needs_login, needs_update or unreachable.
    public let state: String

    public init(id: String, name: String, state: String) {
        self.id = id
        self.name = name
        self.state = state
    }

    init?(json: Any?) {
        guard let fields = json as? [String: Any], let id = fields["id"] as? String,
            let name = fields["name"] as? String, let state = fields["state"] as? String
        else { return nil }
        self.init(id: id, name: name, state: state)
    }

    static func list(_ json: Any?) -> [ServerMachine] {
        (json as? [Any] ?? []).compactMap(ServerMachine.init(json:))
    }
}
