import ArgumentParser
import Foundation

struct ContextCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "context",
        abstract: "Print what an agent in this pane needs to know: its pane, its machine, and as a helper, its parent.",
        discussion: """
            The session hooks `zen setup` installs print this when an agent starts. It runs in a pane on any \
            machine, with or without a ZenTerm window.
            """)

    @OptionGroup var connection: ConnectionOptions

    @Option(help: "Word it for this agent: claude, codex, pi or agy.")
    var agent: AgentContext.Agent?

    @Flag(help: "Return SessionStart hook JSON. Requires --agent agy.")
    var hookJSON = false

    mutating func validate() throws {
        if hookJSON, agent != .agy { throw ValidationError("--hook-json requires --agent agy.") }
    }

    func run() async throws {
        print(try output(for: await Self.context(connection)))
    }

    func output(for context: AgentContext) throws -> String {
        let message = context.text(for: agent)
        guard hookJSON else { return message }
        let data = try JSONEncoder().encode(["injectSteps": [["systemMessage": ["systemMessage": message]]]])
        return String(decoding: data, as: UTF8.self)
    }

    static func context(
        _ connection: ConnectionOptions, environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws(ZenFailure) -> AgentContext {
        guard MachineServer.resolve(environment: environment).caller != nil else {
            throw .app("zen context runs in a ZenTerm pane, where $\(MachineServer.callerKey) names its terminal.")
        }
        let verbs =
            connection.socket == nil
            ? ServerPaneVerbs(server: MachineServer.resolve(environment: environment))
            : try ServerPaneVerbs.showing(connection, environment: environment)
        return try await verbs.server.call { server in
            let panes = try await ServerPanes.read(server, caller: verbs.server.caller, shown: verbs.shown)
            let pane = panes.listing(try panes.pane(nil))
            return AgentContext(
                pane: pane.argument, paneIsZenPane: AgentContext.isZenPane(token: pane.token, environment: environment),
                machine: server.machineName, name: pane.name,
                parent: pane.parent.map(String.init) ?? pane.parentAddress)
        }
    }
}
