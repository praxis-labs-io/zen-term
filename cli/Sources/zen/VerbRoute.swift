import ControlProtocol
import Foundation
import ServerKit

// Which side answers a verb both can: the app while one runs, so zen behaves as it does with a window, else this
// machine's server.
enum VerbRoute {
    case app(ControlClient)
    case server(MachineServer)

    // A pane that no app found by search knows as its caller keeps its own server when that app runs another
    // session, or when several apps answer.
    static func pick(
        _ connection: ConnectionOptions, environment: [String: String] = ProcessInfo.processInfo.environment,
        zen: URL = ServerIdentity.build, sockets: URL = ControlEndpoint.directory
    ) throws(ZenFailure) -> VerbRoute {
        let here = MachineServer.resolve(environment: environment, zen: zen)
        guard let local = try app(connection, on: here, environment: environment, sockets: sockets) else {
            return .server(here)
        }
        return .app(local.client)
    }

    static func app(
        _ connection: ConnectionOptions, on here: MachineServer, environment: [String: String], sockets: URL
    ) throws(ZenFailure) -> (client: ControlClient, view: Result<ViewResult, ZenFailure>?)? {
        let searched = connection.socket == nil && here.caller != nil
        let found: (client: ControlClient, view: Result<ViewResult, ZenFailure>?)?
        do {
            found = try connection.runningApp(environment: environment, directory: sockets)
        } catch  where searched {
            return nil
        }
        guard let (client, view) = found else { return nil }
        if searched, client.caller == nil, let server = (try? view?.get())?.server,
            !ConnectionOptions.isSession(here.endpoint.session, of: server)
        {
            return nil
        }
        return (client, view)
    }
}
