import Foundation

/// The server's in-memory event snapshot: its own live and finished terminals, each added machine's last-seen
/// terminals, and the added machines when the server includes them.
public struct ServerSnapshot: Sendable, Equatable {
    public let terminals: [ServerTerminal]
    public let machines: [ServerMachine]?

    public init(terminals: [ServerTerminal], machines: [ServerMachine]? = nil) {
        self.terminals = terminals
        self.machines = machines
    }

    static func decode(from data: Data) throws -> ServerSnapshot {
        struct Payload: Decodable { let terminals: [ServerTerminal] }
        let terminals: [ServerTerminal]
        do {
            terminals = try JSONDecoder().decode(Payload.self, from: data).terminals
        } catch {
            throw ServerError.malformedReply("events.subscribe: \(error)")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let machines = (object?["machines"] as? [Any]).map(ServerMachine.list)
        return ServerSnapshot(terminals: terminals, machines: machines)
    }
}
