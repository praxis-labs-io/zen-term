import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit

struct WorkspaceCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "workspace", abstract: "Open, switch to and close workspaces.",
        subcommands: [Open.self, New.self, Switch.self, Rename.self, Close.self])

    struct Open: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a workspace by folder or title, or find the one already open, and print it as JSON.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A folder (starting with /, ~ or .), or a title.")
        var workspace: String

        @Flag(help: "Switch to it.")
        var focus = false

        func run() throws {
            let args = ControlArgs(workspace: CommandPath.workspace(workspace), focus: focus)
            let opened = try connection.client(for: .workspaceOpen).send(
                .workspaceOpen, args, expecting: WorkspaceResult.self)
            print(try JSONOutput.text(opened))
        }
    }

    struct New: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a workspace with no config entry and print it as JSON.",
            discussion: "With ZenTerm closed, its shell runs, and the workspace opens when ZenTerm next opens.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "Its folder. The home folder by default.")
        var path: String?

        @Option(help: "Its name. Its active tab's folder by default.")
        var title: String?

        @Flag(help: "Switch to it.")
        var focus = false

        func run() async throws {
            let environment = ProcessInfo.processInfo.environment
            let folder = FileManager.default.currentDirectoryPath
            let at = try path.map(CommandPath.folder)
            let opened = try await ServerPaneVerbs.showing(connection).newWorkspace(
                at: at, title: title, focus: focus
            ) { PaneCommands.Run.launch($0, environment: environment, folder: folder, zen: ServerIdentity.build) }
            if opened.unshown { StandardError.noteUnshown() }
            guard let workspace = opened.workspace else {
                throw ZenFailure.app("The workspace's pane started, and zen could not find it to list.")
            }
            print(try JSONOutput.text(WorkspaceResult(window: opened.window, workspace: workspace)))
        }
    }

    struct Switch: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Switch to a workspace.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A folder, or a title. This pane's workspace by default.")
        var workspace: String?

        func run() throws {
            let args = ControlArgs(workspace: workspace.map(CommandPath.workspace))
            _ = try connection.client(for: .workspaceSwitch).send(.workspaceSwitch, args, expecting: NoPayload.self)
        }
    }

    struct Rename: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Rename a workspace for this session. An empty title clears it.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "The new title.")
        var title: String

        @Option(help: "A folder or a title. This pane's workspace by default.")
        var workspace: String?

        func run() async throws {
            let address = workspace.map(CommandPath.workspace)
            switch try VerbRoute.pick(connection) {
            case .app(let client):
                let args = ControlArgs(workspace: address, title: title)
                _ = try client.send(.workspaceRename, args, expecting: NoPayload.self)
            case .server(let server): try await ServerRename.workspace(address, to: title, through: server)
            }
        }
    }

    struct Close: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Close a workspace. Refuses when something in it is running, or it is the window's last.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A folder, or a title. This pane's workspace by default.")
        var workspace: String?

        @Flag(help: "Close it anyway.")
        var force = false

        func run() async throws {
            let address = workspace.map(CommandPath.workspace)
            switch try VerbRoute.pick(connection) {
            case .app(let client):
                let args = ControlArgs(workspace: address, force: force)
                _ = try client.send(.workspaceClose, args, expecting: NoPayload.self)
            case .server(let server):
                try await server.call { connection in
                    let layout = try await ServerLayout.read(connection, caller: server.caller, offline: true)
                    let place = try layout.workspace(address)
                    try await ServerClose.workspace(place, in: layout).run(on: connection, in: layout, force: force)
                }
            }
        }
    }
}
