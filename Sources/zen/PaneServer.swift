import Foundation
import ServerKit

enum PaneServer {
    static let socketKey = "HC_TERMINAL_SOCKET"

    // A plain socket call, so a launch that can't reach the pane's server never starts or restarts one.
    static func check(terminal: String, socket: String) throws(ZenFailure) {
        let seconds = 2
        do {
            _ = try ServerSocketCall.call(
                "terminal.get", ["terminal": terminal], socket: socket, within: TimeInterval(seconds))
        } catch .timedOut {
            throw .noInstance("This pane's ZenTerm Server at \(socket) didn't answer within \(seconds) seconds.")
        } catch .refused(_, let message, _) {
            throw .app("This pane's ZenTerm Server answered with an error: \(message).")
        } catch {
            throw .noInstance("Couldn't reach this pane's ZenTerm Server at \(socket).")
        }
    }
}
