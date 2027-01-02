import Foundation
import ServerKit

extension TerminalServer {
    /// Makes `change` to the added machine named `machine` through the bundled CLI, off the calling thread, within
    /// `deadline`. Throws `MachineRefused` when the server refuses or a login leaves the machine unconnected, and
    /// another error when the CLI cannot run or finish.
    @concurrent public nonisolated func change(
        _ change: MachineChange, machine: String, deadline: MachineDeadline? = nil
    ) async throws {
        let printed = try runMachine(
            change.arguments(machine: machine), within: deadline ?? MachineDeadline(unattended: change.timeout),
            adding: change.environment)
        if let unconnected = change.unconnected(printed: printed) { throw unconnected }
    }

    /// Logs in to `add.target` through `askpass` and adds it in this server's session, off the calling thread, within
    /// `deadline`. Throws `MachineRefused` when the server refuses, `needsInstall` among them, and another error when
    /// the CLI cannot run, finish or be read.
    @concurrent public nonisolated func add(
        _ add: MachineAdd, askpass: LoginAskpass?, deadline: MachineDeadline? = nil
    ) async throws -> AddedMachine {
        let printed = try runMachine(
            add.arguments(session: connection.endpoint.session),
            within: deadline ?? MachineDeadline(unattended: MachineAdd.timeout),
            adding: askpass?.processEnvironment ?? [:])
        guard let added = AddedMachine(printed: printed) else {
            throw ServerError.commandFailed(command: "machine add", detail: "it printed no machine")
        }
        return added
    }

    private nonisolated func runMachine(
        _ arguments: [String], within deadline: MachineDeadline, adding environment: [String: String]
    ) throws -> Data {
        do {
            return try connection.endpoint.machine(
                arguments, within: deadline.seconds, until: deadline, adding: environment)
        } catch ServerError.refused(let kind, let message, _) {
            throw MachineRefused(kind: kind, message: message)
        }
    }

    /// The commit the bundled server was built from, or nil when its build names none or the CLI cannot run.
    @concurrent public nonisolated func bundledBuild() async -> String? {
        try? connection.endpoint.bundledBuild()
    }
}
