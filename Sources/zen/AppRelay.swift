import ControlProtocol
import Foundation
import ServerKit

// A pane on another machine has no app of its own to answer page verbs. Its server relays them to the app of the core
// that started the pane, which shows it.
struct AppRelay: Sendable {
    let server: MachineServer
    let terminal: String
    let core: String

    // nil outside a pane, and for a pane this machine's own app started.
    static func find(environment: [String: String] = ProcessInfo.processInfo.environment) async throws(ZenFailure)
        -> AppRelay?
    {
        let here = MachineServer.resolve(environment: environment)
        guard let terminal = here.caller else { return nil }
        let starter = try await here.call { connection in
            let starter = try await connection.terminal(terminal).labels[ServerLabel.startedBy]
            return starter == connection.coreID ? nil : starter
        }
        return starter.map { AppRelay(server: here, terminal: terminal, core: $0) }
    }

    func answer<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs, expecting: Payload.Type, within seconds: time_t
    ) async throws(ZenFailure) -> Result<Payload, ControlError> {
        guard let request = try? JSONEncoder().encode(ControlRequest(id: 1, cmd: cmd, args: args)) else {
            throw .app("zen couldn't encode the request.")
        }
        let reply = try await server.call { connection in
            do {
                return try await connection.callApp(request, from: terminal, on: core, timeout: TimeInterval(seconds))
            } catch ServerError.refused(let kind, let message, _)
                where kind == "unavailable" || kind == "machine_unknown"
            {
                throw ZenFailure.noInstance("zen can't reach the app that shows this pane: \(message).")
            }
        }
        return try ControlClient.decode(reply, expecting: Payload.self)
    }
}
