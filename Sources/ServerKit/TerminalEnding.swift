import Foundation

/// Why an attached terminal's stream ended.
public struct TerminalEnding: Decodable, Equatable, Sendable {
    /// `exited`, `killed`, `server_stop` and the other reasons the server's terminal record uses, `closed` for a
    /// stream the server ended without one, or the server's error kind when a reattach was refused.
    public let reason: String
    public let exitCode: Int32?
    public let signal: Int32?

    public init(reason: String, exitCode: Int32? = nil, signal: Int32? = nil) {
        self.reason = reason
        self.exitCode = exitCode
        self.signal = signal
    }

    private enum CodingKeys: String, CodingKey {
        case reason, signal
        case exitCode = "exit_code"
    }
}
