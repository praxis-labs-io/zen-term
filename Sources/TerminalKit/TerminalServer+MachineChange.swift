import Foundation
import ServerKit

extension TerminalServer {
    /// Makes `change` to the added machine named `machine` through the bundled CLI, off the calling thread. Throws
    /// `MachineChangeRefused` when the server refuses, and another error when the CLI cannot run or finish.
    @concurrent public nonisolated func change(_ change: MachineChange, machine: String) async throws {
        do {
            try connection.endpoint.machine(
                change.arguments(machine: machine), within: change.timeout, adding: change.environment)
        } catch ServerError.refused(let kind, let message, _) {
            throw MachineChangeRefused(kind: kind, message: message)
        }
    }

    /// The commit the bundled server was built from, or nil when its build names none or the CLI cannot run.
    @concurrent public nonisolated func bundledBuild() async -> String? {
        try? connection.endpoint.bundledBuild()
    }
}
