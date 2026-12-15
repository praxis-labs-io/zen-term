import ArgumentParser
import ControlProtocol
import Foundation

extension PaneCommands {
    struct AuxiliaryOptions: ParsableArguments {
        @OptionGroup var connection: ConnectionOptions

        @Option(help: "The tab to use, as listed by zen list.")
        var tab: String?

        @Option(help: "Use the active tab of this workspace.")
        var workspace: String?

        @Option(help: "The folder to start in. Defaults to the target tab's folder.")
        var cwd: String?

        @Flag(help: "Show and focus the pane.")
        var focus = false

        @Argument(parsing: .postTerminator, help: "The command and its arguments, after --.")
        var command: [String] = []

        func validate() throws {
            if tab != nil, workspace != nil { throw ValidationError("Pass --tab or --workspace, not both.") }
            if !command.isEmpty, ShellCommandLine.join(command).isEmpty {
                throw ValidationError("Pass a command after --.")
            }
        }

        func args(edge: ListResult.Drawer? = nil, folder: String = FileManager.default.currentDirectoryPath)
            -> ControlArgs
        {
            ControlArgs(
                workspace: workspace.map { CommandPath.workspace($0, in: folder) }, tab: tab,
                focus: focus ? true : nil, edge: edge,
                cwd: cwd.map { $0.hasPrefix("~") ? $0 : CommandPath.absolute($0, in: folder) },
                command: command.isEmpty ? nil : ShellCommandLine.join(command))
        }

        func open(_ verb: ControlCommand, edge: ListResult.Drawer? = nil) throws {
            var client = try connection.client(for: verb)
            client.replyTimeout = ControlClient.replyTimeout(for: verb)
            let opened = try client.send(verb, args(edge: edge), expecting: PaneRunResult.self)
            print(try JSONOutput.text(opened))
        }
    }

    struct Drawer: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Start or reuse a tab's bottom or right drawer. Requires a running ZenTerm app.",
            usage:
                "zen pane drawer <bottom|right> [--tab <id> | --workspace <id>] [--cwd <dir>] [--focus] [-- <cmd...>]",
            discussion: "Prints the terminal address and pane token as JSON. The drawer stays hidden unless --focus "
                + "is passed. Pass no command to reuse a drawer.")

        @Argument(help: "The drawer to open: bottom or right.")
        var edge: ListResult.Drawer

        @OptionGroup var options: AuxiliaryOptions

        func run() throws { try options.open(.paneDrawer, edge: edge) }
    }

    struct Scratch: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Start or reuse a tab's Scratch pane. Requires a running ZenTerm app.",
            usage: "zen pane scratch [--tab <id> | --workspace <id>] [--cwd <dir>] [--focus] [-- <cmd...>]",
            discussion: "Prints the terminal address and pane token as JSON. Scratch stays hidden unless --focus "
                + "is passed. Pass no command to reuse Scratch.")

        @OptionGroup var options: AuxiliaryOptions

        func run() throws { try options.open(.paneScratch) }
    }
}

extension ListResult.Drawer: ExpressibleByArgument {}
