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
        let client = try connection.runningClient(environment: environment, directory: directory)
        guard let client, usesKeymap(of: client, environment: environment) else {
            throw .noInstance("zen shortcut needs a running ZenTerm app for this session.")
        }
        return try client.send(.shortcut, ControlArgs(name: name), expecting: ShortcutResult.self)
    }

    private func usesKeymap(of client: ControlClient, environment: [String: String]) -> Bool {
        if connection.socket != nil || client.caller != nil { return true }
        let inherited = environment[ControlEndpoint.environmentKey].flatMap { $0.isEmpty ? nil : $0 }
        if let inherited { return client.path == inherited }
        return environment[MachineServer.callerKey]?.isEmpty != false
    }
}
