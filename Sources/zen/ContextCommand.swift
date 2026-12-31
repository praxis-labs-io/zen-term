import ArgumentParser
import Foundation
import ServerKit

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
            Read Claude Code's SessionStart hook input from standard input, and remember for that session the \
            machine the person last typed from. Requires --agent claude.
            """)
    var hookInput = false

    @Flag(
        help: """
            For Claude Code's UserPromptSubmit hook: print one line when the person types from another machine than \
            the one this session was last told, reading the hook's input from standard input. Prints nothing \
            otherwise, and nothing when the server is too old, slow or gone. Requires --agent claude.
            """)
    var promptHook = false

    @Flag(
        help: """
            Leave out names and the step that loads the skill, for a Pi extension that adds `zen guide skill` \
            itself. Requires --agent pi.
            """)
    var native = false

    mutating func validate() throws {
        if native, agent != .pi { throw ValidationError("--native requires --agent pi.") }
        if hookJSON, agent != .agy { throw ValidationError("--hook-json requires --agent agy.") }
        if hookInput || promptHook, agent != .claude {
            throw ValidationError("--hook-input and --prompt-hook require --agent claude.")
        }
        if hookInput, promptHook { throw ValidationError("Pass --hook-input or --prompt-hook, not both.") }
    }

    func run() async throws {
        if promptHook {
            if let line = Self.promptLine(hookInput: Self.hookInput(), environment: ProcessInfo.processInfo.environment)
            {
                print(line)
            }
            return
        }
        if hookJSON, Self.startsSubagent(Self.hookInput()) { return }
        let session = hookInput ? Self.session(in: Self.hookInput()) : nil
        let (context, typed) = try await Self.context(connection)
        if let session, let typed { ToldMachines().remember(typed, told: session) }
        print(try output(for: context))
    }

    private static func hookInput() -> Data? {
        isatty(STDIN_FILENO) == 0 ? try? FileHandle.standardInput.readToEnd() : nil
    }

    static func session(in hookInput: Data?) -> String? {
        struct Input: Decodable {
            let sessionId: String

            private enum CodingKeys: String, CodingKey {
                case sessionId = "session_id"
            }
        }
        return hookInput.flatMap { try? JSONDecoder().decode(Input.self, from: $0) }?.sessionId
    }

    // The hook holds the prompt until it answers, so every call shares one deadline.
    static let promptDeadline: TimeInterval = 1

    static func promptLine(hookInput: Data?, environment: [String: String], told: ToldMachines = ToldMachines())
        -> String?
    {
        guard let session = session(in: hookInput), let terminal = environment[MachineServer.callerKey],
            !terminal.isEmpty, let socket = environment[PaneServer.socketKey], socket.hasPrefix("/")
        else { return nil }
        let deadline = Date(timeIntervalSinceNow: promptDeadline)
        let machineSwitch = MachineSwitch(
            call: { method, params in
                try ServerSocketCall.call(
                    method, params, socket: socket, within: max(0.01, deadline.timeIntervalSinceNow))
            }, told: told)
        return machineSwitch.line(terminal: terminal, session: session)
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

    // With the server id of the machine the context names as the person's: the one they last typed from, else this one.
    static func context(
        _ connection: ConnectionOptions, environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws(ZenFailure) -> (context: AgentContext, typed: String?) {
        guard MachineServer.resolve(environment: environment).caller != nil else {
            throw .app("zen context runs in a ZenTerm pane, where $\(MachineServer.callerKey) names its terminal.")
        }
        let verbs =
            connection.socket == nil
            ? ServerPaneVerbs(server: MachineServer.resolve(environment: environment))
            : try ServerPaneVerbs.showing(connection, environment: environment)
        return try await verbs.server.call { server in
            let panes = try await ServerPanes.read(server, caller: verbs.server.caller, shown: verbs.shown)
            let terminal = try panes.pane(nil)
            let pane = panes.listing(terminal).carrying(lastTyped: panes.lastTyped(terminal, now: Date()))
            let context = AgentContext(pane: pane, machine: server.machineName) { address in
                (try? panes.pane(.name(address)))?.address == address
            }
            return (context, terminal.lastTyped?.machine ?? server.coreID)
        }
    }
}
