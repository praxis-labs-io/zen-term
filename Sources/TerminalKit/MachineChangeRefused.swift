import Foundation

/// The server refused a `MachineChange`. `kind` is its stable error kind, such as `machine_unknown`, and the
/// description is its message.
public struct MachineChangeRefused: LocalizedError, Equatable, Sendable {
    public let kind: String
    public let message: String

    public var errorDescription: String? { message }
}
