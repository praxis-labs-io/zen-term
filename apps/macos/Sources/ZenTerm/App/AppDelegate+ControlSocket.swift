import AppLog
import Foundation

extension AppDelegate {
    // zen in a pane on another machine reaches this app through that machine's server, then this app's server.
    func registerControlSocket() {
        guard let server = terminalServer else { return }
        let socket = ControlServer.socketPath
        Task {
            do {
                try await server.registerApp(socket: socket)
            } catch {
                Log.warning("control: the server did not take this app's socket: \(error)", category: .control)
            }
        }
    }
}
