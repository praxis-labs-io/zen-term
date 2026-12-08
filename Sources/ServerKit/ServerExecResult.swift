import Foundation

/// What `machine.exec` reports about one program it ran without a terminal.
public struct ServerExecResult: Sendable, Equatable, Decodable {
    /// The exit code, or nil when a signal ended the program.
    public let code: Int32?
    /// The signal that ended the program, when one did.
    public let signal: Int32?
    public let stdout: Data
    public let stderr: Data
    /// The server ended the program at its timeout; the output is what came before.
    public let timedOut: Bool
    /// The program wrote more than the server keeps: 8 MB of stdout, 1 MB of stderr.
    public let truncated: Bool

    public init(
        code: Int32?, signal: Int32? = nil, stdout: Data, stderr: Data, timedOut: Bool = false, truncated: Bool = false
    ) {
        self.code = code
        self.signal = signal
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.truncated = truncated
    }

    private enum CodingKeys: String, CodingKey {
        case code, signal, stdout, stderr, truncated
        case timedOut = "timed_out"
    }
}
