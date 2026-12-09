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

    /// The text of the file at `path` on the machine named `machine` through `file.read`, a relative path starting in
    /// that machine's home. Throws when the server cannot be reached or refuses the call, such as for a missing file.
    public nonisolated func readFile(_ path: String, on machine: String) async throws -> String {
        try await connection.connect()
        return try await connection.readFile(path, on: machine)
    }
}
