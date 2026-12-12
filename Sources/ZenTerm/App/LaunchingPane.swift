import Foundation
import TerminalKit

// The pane a build was launched from, which its server names in every program's environment. A Finder launch has none.
struct LaunchingPane {
    static let terminalKey = "HC_TERMINAL_ID"
    static let sessionKey = "HC_SESSION"

    let terminal: String
    let session: String?
    let environment: [String: String]
    let serverExecutable: URL

    init?(environment: [String: String], serverExecutable: URL) {
        guard let terminal = environment[Self.terminalKey], !terminal.isEmpty else { return nil }
        self.terminal = terminal
        session = environment[Self.sessionKey].flatMap { $0.isEmpty ? nil : $0 }
        self.environment = environment
        self.serverExecutable = serverExecutable
    }

    @MainActor
    func tellUserQuit(within timeout: TimeInterval) async {
        await TerminalServer.tellUserQuit(
            terminal, executable: serverExecutable, session: session, environment: environment, within: timeout)
    }
}
