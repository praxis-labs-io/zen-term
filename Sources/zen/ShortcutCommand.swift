import ArgumentParser
import ControlProtocol
import Foundation

struct ShortcutCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shortcut", abstract: "Print a keymap action's active shortcut from ZenTerm as JSON.")

    @OptionGroup var connection: ConnectionOptions

    @Argument(help: "The action's config name, as for zen action.")
    var name: String

    func run() throws {
        print(try JSONOutput.text(lookup()))
    }

    func lookup(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        directory: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> ShortcutResult {
        guard let (client, view) = try connection.runningApp(environment: environment, directory: directory),
            usesKeymap(of: client, server: (try? view?.get())?.server, environment: environment)
        else {
            throw .noInstance("zen shortcut needs a running ZenTerm app for this session.")
        }
        return try client.send(.shortcut, ControlArgs(name: name), expecting: ShortcutResult.self)
    }

    private func usesKeymap(
        of client: ControlClient, server: ViewResult.Server?, environment: [String: String]
    ) -> Bool {
        if connection.socket != nil || client.caller != nil { return true }
        let inherited = environment[ControlEndpoint.environmentKey].flatMap { $0.isEmpty ? nil : $0 }
        if inherited == client.path { return true }
        if let server {
            let session = MachineServer.resolve(environment: environment).endpoint.session
            return ConnectionOptions.isSession(session, of: server)
        }
        return inherited == nil && environment[MachineServer.callerKey]?.isEmpty != false
    }
}
