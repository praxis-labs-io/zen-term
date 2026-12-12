import Foundation

// The pane a build was launched from, which its server names in every program's environment. A Finder launch has none.
struct LaunchingPane: Equatable {
    static let terminalKey = "HC_TERMINAL_ID"
    static let socketKey = "HC_TERMINAL_SOCKET"

    let terminal: String
    let socket: String

    init?(environment: [String: String]) {
        guard let terminal = environment[Self.terminalKey], !terminal.isEmpty,
            let socket = environment[Self.socketKey], !socket.isEmpty
        else { return nil }
        self.terminal = terminal
        self.socket = socket
    }
}
