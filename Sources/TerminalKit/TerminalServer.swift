import AppLog
import Foundation
import ServerKit

/// The app's one connection to zen-server, and the surfaces that show its terminals. Main thread only.
@MainActor
public final class TerminalServer {
    private let connection: ServerConnection
    private var links: [ObjectIdentifier: ServerTerminalLink] = [:]
    private var isDetaching = false

    /// `session` nil is the server's default session; `environment` goes to the server process it starts.
    public init(executable: URL, session: String?, environment: [String: String] = [:]) {
        connection = ServerConnection(
            endpoint: ServerEndpoint(executable: executable, session: session, environment: environment))
    }

    /// Runs `config`'s command in a new terminal labeled `labels` and shows it in `surface`. Starts `config` directly
    /// when it names no command or the server cannot run it. A surface terminated later ends its terminal.
    public func start(_ surface: TerminalSurface, _ config: TerminalSurfaceConfig, labels: [String: String]) {
        guard let ghostty = surface as? GhosttySurface, !isDetaching,
            let request = Self.request(for: config, labels: labels, inherited: ProcessInfo.processInfo.environment)
        else { return surface.start(config) }
        let link = ServerTerminalLink(surface: ghostty, server: self)
        links[ObjectIdentifier(surface)] = link
        Task {
            do {
                try await connection.connect()
                let terminal = try await connection.run(request)
                launched(terminal.address, in: link, config: config)
            } catch {
                Log.warning("server terminal did not start, running the pane directly: \(error)", category: .surface)
                forget(link)
                ghostty.start(config)
            }
        }
    }

    /// Whether `surface` shows a server terminal or is waiting for one.
    public func serves(_ surface: TerminalSurface) -> Bool {
        links[ObjectIdentifier(surface)] != nil
    }

    /// Stops every stream and leaves every terminal running. A surface terminated after this detaches, never ends.
    public func detachAll() {
        isDetaching = true
        for link in links.values { link.end()?.detach() }
        links = [:]
    }

    static func request(for config: TerminalSurfaceConfig, labels: [String: String], inherited: [String: String])
        -> TerminalRunRequest?
    {
        guard let command = config.command else { return nil }
        let launch = ShellIntegrationLaunch(argv: [command] + config.args, inherited: inherited)
        let environment = inherited.merging(launch.environment) { $1 }.merging(config.environment) { $1 }
        return TerminalRunRequest(
            argv: launch.argv, cwd: config.workingDirectory?.path, environment: environment, labels: labels)
    }

    private func launched(_ address: String, in link: ServerTerminalLink, config: TerminalSurfaceConfig) {
        guard links[link.key] === link, let surface = link.surface else {
            return end(address)
        }
        link.address = address
        var external = config
        external.command = nil
        external.args = []
        link.feed = surface.startExternal(external, host: link)
        guard surface.isStarted else {
            forget(link)
            return end(address)
        }
        let size = link.size ?? surface.cellMetrics.map { ($0.columns, $0.rows) } ?? (80, 24)
        let onEvent: @Sendable (ServerAttachment.Event) -> Void = { [weak link] event in link?.receive(event) }
        Task {
            do {
                let attachment = try await connection.attach(
                    address, columns: size.0, rows: size.1, onEvent: onEvent)
                if !link.bind(attachment) { attachment.detach() }
            } catch {
                Log.warning("server terminal \(address) did not attach: \(error)", category: .surface)
                end(address)
                ended(link, TerminalEnding(reason: "unattached"))
            }
        }
    }

    func terminated(_ link: ServerTerminalLink) {
        let attachment = link.end()
        attachment?.detach()
        forget(link)
        if !isDetaching, let address = link.address { end(address) }
    }

    func ended(_ link: ServerTerminalLink, _ ending: TerminalEnding) {
        guard links[link.key] === link, let surface = link.surface else { return }
        link.end()
        forget(link)
        surface.delegate?.surfaceDidExit(surface, code: ending.exitCode)
    }

    private func forget(_ link: ServerTerminalLink) {
        if links[link.key] === link { links[link.key] = nil }
    }

    private func end(_ address: String) {
        guard !isDetaching else { return }
        Task { _ = try? await connection.kill(address) }
    }
}
