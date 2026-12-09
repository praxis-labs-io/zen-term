import Foundation
import ServerKit

extension TerminalServer {
    /// Makes `change` to the added machine named `machine` through the bundled CLI, off the calling thread. Throws
    /// `MachineRefused` when the server refuses, and another error when the CLI cannot run or finish.
    @concurrent public nonisolated func change(_ change: MachineChange, machine: String) async throws {
        _ = try runMachine(change.arguments(machine: machine), within: change.timeout, adding: change.environment)
    }

    /// Logs in to `add.target` through `askpass` and adds it, off the calling thread. Throws `MachineRefused` when
    /// the server refuses, `needsInstall` among them, and another error when the CLI cannot run, finish or be read.
    @concurrent public nonisolated func add(_ add: MachineAdd, askpass: LoginAskpass?) async throws -> AddedMachine {
        let printed = try runMachine(
            add.arguments(), within: MachineAdd.timeout, adding: askpass?.processEnvironment ?? [:])
        guard let added = AddedMachine(printed: printed) else {
            throw ServerError.commandFailed(command: "machine add", detail: "it printed no machine")
        }
        return added
    }

    private nonisolated func runMachine(
        _ arguments: [String], within timeout: TimeInterval, adding environment: [String: String]
    ) throws -> Data {
        do {
            return try connection.endpoint.machine(arguments, within: timeout, adding: environment)
        } catch ServerError.refused(let kind, let message, _) {
            throw MachineRefused(kind: kind, message: message)
        }
    }

    /// The commit the bundled server was built from, or nil when its build names none or the CLI cannot run.
    @concurrent public nonisolated func bundledBuild() async -> String? {
        try? connection.endpoint.bundledBuild()
    }
}
