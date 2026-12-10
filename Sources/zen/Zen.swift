import ArgumentParser
import ControlProtocol

struct Zen: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "zen",
        abstract: "Control a running ZenTerm.",
        version: BundleVersion.current,
        subcommands: [
            Hello.self, List.self, WorkspaceCommands.self, TabCommands.self, PaneCommands.self, WorktreeCommands.self,
            WaitCommand.self, AwakeCommands.self, Action.self, SetupCommands.self,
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
            try await MachineServer.resolve().call { _ in }
            print(try JSONOutput.text(HelloResult(app: BundleVersion.current)))
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print every window, workspace, tab, pane and drawer, as JSON.")

        @OptionGroup var connection: ConnectionOptions

        @Flag(help: "Print an indented tree instead of JSON.")
        var pretty = false

        func run() throws {
            let client = try connection.client(for: .list)
            let list = try client.send(.list, expecting: ListResult.self)
            print(pretty ? ListTree.text(list, caller: client.caller?.pane) : try JSONOutput.text(list))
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

    private static func printError(_ text: String) {
        var standardError = StandardError()
        print(text, to: &standardError)
    }
}
