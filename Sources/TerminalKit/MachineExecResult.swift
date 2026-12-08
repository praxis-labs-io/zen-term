import Foundation

/// What one program run on a machine without a terminal exited with and wrote.
public struct MachineExecResult: Equatable, Sendable {
    /// The exit code, or nil when a signal ended the program.
    public let code: Int32?
    public let stdout: Data
    public let stderr: Data
    /// The program ran out of time and was ended.
    public let timedOut: Bool
    /// The program wrote more than the server keeps, so `stdout` or `stderr` is cut.
    public let truncated: Bool

    public init(code: Int32?, stdout: Data, stderr: Data, timedOut: Bool, truncated: Bool) {
        self.code = code
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.truncated = truncated
    }
}
