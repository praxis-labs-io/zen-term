import Foundation

/// The server refused to add or change a machine. `kind` is its stable error kind, such as `machine_unknown` or
/// `hc_missing`, and the description is its message.
public struct MachineRefused: LocalizedError, Equatable, Sendable {
    public let kind: String
    public let message: String

    public init(kind: String, message: String) {
        self.kind = kind
        self.message = message
    }

    public var errorDescription: String? { message }

    /// The refusal a machine's reported line stands for, from the JSON view the server sends after a dial or a login,
    /// or nil when the line is connected.
    public static func unconnected(reported view: Data) -> MachineRefused? {
        let object = (try? JSONSerialization.jsonObject(with: view)) as? [String: Any]
        let state = object?["state"] as? String
        guard state != "connected" else { return nil }
        let why = (object?["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let message =
            switch state {
            case "needs_update": "its ZenTerm Server needs an update"
            case "needs_login": "it still needs a login"
            case "connecting": "it is still connecting"
            case "unreachable": why ?? "ZenTerm can't reach it"
            case let state?: "it is \(state)"
            case nil: "the server said nothing about the connection"
            }
        return MachineRefused(kind: state ?? "unknown", message: message)
    }

    /// Whether the machine has no server, or one too old to talk to, so installing this Mac's would let it connect.
    public var needsInstall: Bool { kind == "hc_missing" || kind == "incompatible" }
}
