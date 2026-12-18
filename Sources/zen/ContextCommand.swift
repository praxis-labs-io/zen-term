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

    @Option(help: "Word it for this agent: claude, pi or agy.")
    var agent: AgentContext.Agent?

    @Flag(
        help: """
            Return SessionStart hook JSON, reading the hook's input from standard input. Prints nothing in a \
            built-in subagent. Requires --agent agy.
            """)
    var hookJSON = false

    @Flag(
        help: """
            Leave out names and the step that loads the skill, for a Pi extension that adds `zen guide skill` \
            itself. Requires --agent pi.
            """)
    var native = false

    mutating func validate() throws {
        if native, agent != .pi { throw ValidationError("--native requires --agent pi.") }
        if hookJSON, agent != .agy { throw ValidationError("--hook-json requires --agent agy.") }
    }

    func run() async throws {
        if hookJSON, isatty(STDIN_FILENO) == 0,
            Self.startsSubagent(try? FileHandle.standardInput.readToEnd())
        {
            return
        }
        print(try output(for: await Self.context(connection)))
    }

    // Input that names no root counts as a root session, so a changed hook format never drops its message.
    static func startsSubagent(_ hookInput: Data?) -> Bool {
        struct Conversation: Decodable {
            let conversationId: String
            let rootConversationId: String
        }
        guard let hookInput, let conversation = try? JSONDecoder().decode(Conversation.self, from: hookInput),
            !conversation.conversationId.isEmpty, !conversation.rootConversationId.isEmpty
        else { return false }
        return conversation.conversationId != conversation.rootConversationId
    }

    func output(for context: AgentContext) throws -> String {
        let message = context.text(for: agent, native: native)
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
            return AgentContext(pane: pane, machine: server.machineName) { address in
                (try? panes.pane(.name(address)))?.address == address
            }
        }
    }
}
