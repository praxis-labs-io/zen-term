import ControlProtocol
import Foundation
import ServerKit

// The ZenTerm Server of the machine zen runs on. Inside a pane it is the pane's own, by `HC_SESSION`; outside one it is
// the session of the ZenTerm build zen ships in, as that app reaches it.
struct MachineServer: Sendable {
    static let sessionKey = "HC_SESSION"
    static let callerKey = "HC_TERMINAL_ID"

    let endpoint: ServerEndpoint
    let caller: String?

    static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment, zen: URL = ServerIdentity.build
    ) -> MachineServer {
        let (bundle, app) = build(of: zen)
        let session =
            environment[sessionKey].flatMap { $0.isEmpty ? nil : $0 }
            ?? ServerIdentity.session(
                flavor: SocketFlavor.name(
                    bundleURL: bundle, bundleIdentifier: Bundle(url: bundle)?.bundleIdentifier, executable: app))
        return MachineServer(
            endpoint: ServerEndpoint(
                executable: ServerIdentity.executable(bundleURL: bundle, executable: app), session: session),
            caller: environment[callerKey].flatMap { $0.isEmpty ? nil : $0 })
    }

    // The server an app's view names. An empty `HC_SESSION` is the default session, so a shell's own session never
    // stands in for the app's.
    static func serving(_ server: ViewResult.Server) -> MachineServer {
        MachineServer(
            endpoint: ServerEndpoint(
                executable: URL(fileURLWithPath: server.executable), session: server.session,
                environment: [sessionKey: server.session ?? ""]),
            caller: nil)
    }

    // zen sits beside the app's executable, in `Contents/MacOS` of a bundle or in a bare build's products folder.
    static func build(of zen: URL) -> (bundle: URL, executable: URL) {
        let folder = zen.resolvingSymlinksInPath().deletingLastPathComponent()
        let app = folder.appendingPathComponent("ZenTerm")
        let bundle = folder.deletingLastPathComponent().deletingLastPathComponent()
        guard folder.lastPathComponent == "MacOS", bundle.pathExtension == "app" else { return (folder, app) }
        return (bundle, app)
    }

    func call<Answer>(_ work: (ServerConnection) async throws -> Answer) async throws(ZenFailure) -> Answer {
        let connection = ServerConnection(endpoint: endpoint, restartsServer: false)
        defer { connection.close() }
        do {
            try await connection.connect()
            return try await work(connection)
        } catch let failure as ZenFailure {
            throw failure
        } catch {
            throw Self.failure(error)
        }
    }

    static func failure(_ error: Error) -> ZenFailure {
        switch error {
        case let failure as ZenFailure:
            return failure
        case ServerError.launchFailed(let detail):
            return .noInstance("zen couldn't reach this machine's ZenTerm Server: \(detail)")
        case ServerError.refused(_, let message, _):
            return .app(message)
        default:
            return .app(error.localizedDescription)
        }
    }
}
