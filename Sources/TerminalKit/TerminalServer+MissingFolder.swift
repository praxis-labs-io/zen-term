import AppLog
import ServerKit

extension TerminalServer {
    // The server names only the program when its folder is missing, so only a run in another folder tells the two apart.
    static func run(
        _ request: TerminalRunRequest, orAt home: String?, whenShell isShell: Bool, pane: String,
        via run: (TerminalRunRequest) async throws -> ServerTerminal
    ) async throws -> ServerTerminal {
        do {
            return try await run(request)
        } catch let error as ServerError
            where isShell && request.cwd != nil && request.cwd != home && namesMissingFile(error)
        {
            guard let home else { throw error }
            var atHome = request
            atHome.cwd = home
            let terminal = try await run(atHome)
            Log.error("\(pane): its folder is gone, started its shell at home: \(error)", category: .surface)
            return terminal
        }
    }

    static func isShell(_ config: TerminalSurfaceConfig) -> Bool {
        guard let command = config.command else { return false }
        return config.restartShell == [command] + config.args
    }

    // ENOENT, in the words Rust's `io::Error` ends with on macOS and Linux. A run that timed out may still start, so it never matches.
    private static func namesMissingFile(_ error: ServerError) -> Bool {
        guard case .refused(kind: "spawn_failed", let message, _) = error else { return false }
        return message.hasSuffix("(os error 2)")
    }
}
