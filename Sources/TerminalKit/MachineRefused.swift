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

    /// Whether the machine has no server, or one too old to talk to, so installing this Mac's would let it connect.
    public var needsInstall: Bool { kind == "hc_missing" || kind == "incompatible" }
}
