import Foundation
import ServerKit

extension TerminalServer {
    /// Runs `argv` in `folder` on the machine named `machine` (nil: the server's own) through `machine.exec`, ended
    /// after `timeout` seconds. Throws when the server cannot be reached or refuses the call, such as `machine_unknown`.
    public nonisolated func exec(_ argv: [String], in folder: String?, on machine: String?, timeout: TimeInterval)
        async throws -> MachineExecResult
    {
        try await connection.connect()
        let result = try await connection.exec(argv, in: folder, on: machine, timeout: timeout)
        return MachineExecResult(
            code: result.code, stdout: result.stdout, stderr: result.stderr, timedOut: result.timedOut,
            truncated: result.truncated)
    }
}
