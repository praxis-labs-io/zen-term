import ControlProtocol
import TerminalKit

enum PaneEnvironment {
    static func variables(base: [String: String], token: Int) -> [String: String] {
        var variables = NavSocketServer.env(token: token)
        variables[ControlEndpoint.environmentKey] = ControlServer.socketPath
        return base.merging(variables) { _, new in new }
    }

    // Each names this Mac's sockets or a token only this Mac's app resolves, so a launch on another machine sends none.
    static func leavingThisMac(_ launch: TerminalSurfaceConfig) -> TerminalSurfaceConfig {
        guard launch.machine != nil else { return launch }
        let thisMacOnly = variables(base: [:], token: 0).keys
        var launch = launch
        launch.environment = launch.environment.filter { !thisMacOnly.contains($0.key) }
        return launch
    }
}
