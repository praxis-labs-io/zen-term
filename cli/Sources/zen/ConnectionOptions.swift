import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit

struct ConnectionOptions: ParsableArguments {
    @Option(help: "The control socket to use. Defaults to $ZEN_CONTROL_SOCK, or the one running ZenTerm.")
    var socket: String?

    func client(
        for command: ControlCommand, environment: [String: String] = ProcessInfo.processInfo.environment,
        directory: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> ControlClient {
        guard let client = try runningClient(environment: environment, directory: directory) else {
            let verb = command.rawValue.replacingOccurrences(of: ".", with: " ")
            throw .noInstance("ZenTerm is not running on this Mac. `zen \(verb)` needs its window.")
        }
        return client
    }

    func runningClient(
        environment: [String: String] = ProcessInfo.processInfo.environment, directory: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> ControlClient? {
        try runningApp(environment: environment, directory: directory)?.client
    }

    // The app's view, when finding the caller needed it, so a route can read its session without asking again.
    func runningApp(
        environment: [String: String] = ProcessInfo.processInfo.environment, directory: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> (client: ControlClient, view: Result<ViewResult, ZenFailure>?)? {
        try Self.runningApp(socket: socket, environment: environment, directory: directory)
    }

    static func runningApp(
        socket: String?, environment: [String: String], directory: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> (client: ControlClient, view: Result<ViewResult, ZenFailure>?)? {
        guard let path = try SocketDiscovery.resolve(explicit: socket, environment: environment, directory: directory)
        else { return nil }
        let client = ControlClient(path: path, caller: Self.caller(for: path, environment: environment))
        guard client.caller == nil, let terminal = environment[MachineServer.callerKey], !terminal.isEmpty
        else { return (client, nil) }
        let result = Result { () throws(ZenFailure) in try client.send(.view, expecting: ViewResult.self) }
        guard case .success(let view) = result else { return (client, result) }
        let session = MachineServer.resolve(environment: environment).endpoint.session
        return (ControlClient(path: path, caller: Self.caller(of: terminal, on: session, shownIn: view)), result)
    }

    /// A pane token is only meaningful to the instance that minted it, which is the one in `$ZEN_CONTROL_SOCK`.
    static func caller(
        for path: String, environment: [String: String], cwd: String = FileManager.default.currentDirectoryPath
    ) -> ControlCaller? {
        guard path == environment[ControlEndpoint.environmentKey],
            let pane = environment["ZEN_PANE"].flatMap(Int.init)
        else { return nil }
        return ControlCaller(pane: pane, cwd: cwd)
    }

    // A pane another Mac started has no `$ZEN_PANE` for this Mac's app, which shows its terminal when both reach the
    // same server session.
    static func caller(
        of terminal: String, on session: String?, shownIn view: ViewResult,
        cwd: String = FileManager.default.currentDirectoryPath
    ) -> ControlCaller? {
        guard let server = view.server, isSession(session, of: server),
            let pane = view.pane(address: terminal)?.token
        else { return nil }
        return ControlCaller(pane: pane, cwd: cwd)
    }

    // The app reports the default session as nil or empty.
    static func isSession(_ session: String?, of server: ViewResult.Server) -> Bool {
        server.session.flatMap { $0.isEmpty ? nil : $0 } == session
    }
}
