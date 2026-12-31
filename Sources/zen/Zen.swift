import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit

struct Zen: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "zen",
        abstract: "Control a running ZenTerm.",
        version: BundleVersion.current,
        subcommands: [
            Hello.self, List.self, WorkspaceCommands.self, TabCommands.self, PaneCommands.self, WorktreeCommands.self,
            WaitCommand.self, MachineCommands.self, ContextCommand.self, AwakeCommands.self, Action.self,
            SetupCommands.self, GuideCommand.self, PageCommands.self, AgyCommand.self, ShortcutCommand.self,
            LessonCommand.self,
        ])

    // Parses `--socket` before the subcommand; argument-parser hands the value to the subcommand's own copy.
    @OptionGroup var connection: ConnectionOptions

    struct Hello: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Print the app version and the protocol version it speaks, as JSON, once this machine's server answers."
        )

        @OptionGroup var connection: ConnectionOptions

        func run() async throws {
            try await ServerPaneVerbs.showing(connection).server.call { _ in }
            print(try JSONOutput.text(HelloResult(app: BundleVersion.current)))
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print every window, workspace, tab, pane and drawer, as JSON.")

        @OptionGroup var connection: ConnectionOptions

        @Flag(help: "Print an indented tree instead of JSON.")
        var pretty = false

        func run() async throws {
            let list: ListResult
            let caller: String?
            switch try VerbRoute.pick(connection) {
            case .app(let client):
                let view = try client.send(.view, expecting: ViewResult.self)
                list = ServerListing.list(await Self.terminals(of: view.server), view: view)
                caller = client.caller?.pane.flatMap { view.pane(token: $0)?.argument }
            case .server(let server):
                let layout = try await server.call { try await ServerLayout.read($0, caller: server.caller) }
                for line in ServerListing.unlisted(layout) { Zen.printError("zen: \(line)") }
                list = ServerListing.list(layout, view: nil)
                caller = layout.callerTerminal?.address
            }
            print(pretty ? ListTree.text(list, caller: caller) : try JSONOutput.text(list))
        }

        // The app's own server, whose addresses its view names. The view already holds the app's facts for each pane,
        // so a server that can't be read leaves them as the app gave them.
        private static func terminals(of server: ViewResult.Server?) async -> ServerLayout {
            let empty = ServerLayout(terminals: [], machines: [], documents: [], caller: nil)
            guard let server else { return empty }
            let machine = MachineServer.serving(server)
            return (try? await machine.call { try await ServerLayout.read($0, caller: nil, documents: false) }) ?? empty
        }
    }

    struct Action: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run a keymap action in the key window, as its shortcut would.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "The action's config name, like toggle_sidebar or split_vertical.")
        var name: String

        func run() throws {
            _ = try connection.client(for: .action).send(.action, ControlArgs(name: name), expecting: NoPayload.self)
        }
    }

    static func exitCode(running arguments: [String]) async -> Int32 {
        var command: ParsableCommand
        do {
            command = try parseAsRoot(arguments)
        } catch {
            return finish(error, usage: true)
        }
        do {
            if var served = command as? AsyncParsableCommand {
                try await served.run()
            } else {
                try command.run()
            }
            return 0
        } catch {
            return finish(error, usage: false)
        }
    }

    static func finish(_ error: Error, usage: Bool) -> Int32 {
        if let failure = error as? ZenFailure {
            if !failure.message.isEmpty { printError("zen: \(failure.message)") }
            return failure.exitCode
        }
        let code = exitCode(for: error)
        if code == .success {
            print(fullMessage(for: error))
            return 0
        }
        printError(fullMessage(for: error))
        return usage || error is ValidationError ? ZenFailure.usageCode : ZenFailure.appErrorCode
    }

    static func printError(_ text: String) {
        var standardError = StandardError()
        print(text, to: &standardError)
    }
}
