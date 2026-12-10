import ControlProtocol
import Foundation
import ServerKit

// Which side answers a verb both can: the app while one runs, so zen behaves as it does with a window, else this
// machine's server.
enum VerbRoute {
    case app(ControlClient)
    case server(MachineServer)

    static func pick(
        _ connection: ConnectionOptions, environment: [String: String] = ProcessInfo.processInfo.environment,
        zen: URL = ServerIdentity.build, sockets: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> VerbRoute {
        guard let client = try connection.runningClient(environment: environment, directory: sockets) else {
            return .server(MachineServer.resolve(environment: environment, zen: zen))
        }
        return .app(client)
    }
}
