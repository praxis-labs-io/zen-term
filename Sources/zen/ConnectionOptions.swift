import ArgumentParser
import ControlProtocol
import Foundation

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
        guard let path = try SocketDiscovery.resolve(explicit: socket, environment: environment, directory: directory)
        else { return nil }
        return ControlClient(path: path, caller: Self.caller(for: path, environment: environment))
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
}
