import Foundation
import TerminalKit
import WorktreeKit

extension MachineCommand {
    static func remoteTransport(through server: TerminalServer) -> RemoteTransport {
        { invocation in
            let machine: String? = if case .remote(let name) = invocation.machine { name } else { nil }
            let result = try await server.exec(
                invocation.argv, in: invocation.folder?.path, on: machine, timeout: invocation.timeout)
            guard !result.timedOut else { throw Subprocess.TimedOut() }
            guard !result.truncated else { throw Truncated(program: invocation.argv.first ?? "") }
            return Subprocess.Output(
                status: result.code ?? -1,
                stdout: String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                stderr: String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
