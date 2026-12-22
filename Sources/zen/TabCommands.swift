import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit

struct TabCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tab", abstract: "Open, select, move, rename and close tabs.",
        subcommands: [New.self, Select.self, Move.self, Rename.self, Close.self])

    struct New: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a tab behind the one showing, and print its address and pane as JSON.",
            discussion: "With ZenTerm closed, its shell runs, and its tab opens when ZenTerm next opens. "
                + "Its address is then the tab's key.")

        @OptionGroup var connection: ConnectionOptions

        @Option(help: "A folder, or a title. This pane's workspace by default.")
        var workspace: String?

        @Option(help: "The folder it starts in. This pane's folder by default.")
        var cwd: String?

        @Option(help: "A command to run in it.")
        var cmd: String?

        @Flag(help: "Show it.")
        var focus = false

        func run() async throws {
            let environment = ProcessInfo.processInfo.environment
            let folder = FileManager.default.currentDirectoryPath
            let asked = try cwd.map { $0.hasPrefix("/") || $0.hasPrefix("~") ? $0 : try CommandPath.folder($0) }
            let opened = try await ServerPaneVerbs.showing(connection).newTab(
                running: cmd, in: workspace.map(CommandPath.workspace), cwd: asked, focus: focus
            ) { PaneCommands.Run.launch($0, environment: environment, folder: folder, zen: ServerIdentity.build) }
            if opened.unshown { StandardError.noteUnshown() }
            print(try JSONOutput.text(opened.printed(withTab: true)))
        }
    }

    struct Select: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show a tab.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A tab address like w1.t3. This pane's tab by default.")
        var tab: String?

        func run() throws {
            _ = try connection.client(for: .tabSelect).send(
                .tabSelect, ControlArgs(tab: tab), expecting: NoPayload.self)
        }
    }

    struct Move: ParsableCommand {
        enum Direction: String, ExpressibleByArgument, CaseIterable {
            case left, right
        }

        static let configuration = CommandConfiguration(
            abstract: "Move a tab along its tab bar or to another workspace, and print that workspace's tabs as JSON.",
            discussion: "A workspace in the same window, on the same machine. Refuses when it is already there.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A tab address like w1.t3. This pane's tab by default.")
        var tab: String?

        @Option(help: "left or right.")
        var dir: Direction?

        @Option(help: "How many places, with --dir. It stops at the end.")
        var by: Int?

        @Option(help: "The workspace it moves to: a folder, or a title.")
        var workspace: String?

        @Flag(help: "Show it where it lands.")
        var focus = false

        var step: Int? { dir.map { $0 == .left ? -(by ?? 1) : (by ?? 1) } }

        func validate() throws {
            guard (dir == nil) != (workspace == nil) else { throw ValidationError("Pass --dir or --workspace.") }
            guard by == nil || dir != nil else { throw ValidationError("--by goes with --dir.") }
            guard (by ?? 1) > 0 else { throw ValidationError("--by takes 1 or more.") }
        }

        func run() throws {
            let args = ControlArgs(
                workspace: workspace.map(CommandPath.workspace), tab: tab, focus: focus, step: step)
            let moved = try connection.client(for: .tabMove).send(.tabMove, args, expecting: TabMoveResult.self)
            print(try JSONOutput.text(moved))
        }
    }

    struct Rename: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Rename a tab. An empty title clears it.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "The new title.")
        var title: String

        @Option(help: "A tab address like w1.t3. This pane's tab by default.")
        var tab: String?

        func run() async throws {
            switch try VerbRoute.pick(connection) {
            case .app(let client):
                _ = try client.send(.tabRename, ControlArgs(tab: tab, title: title), expecting: NoPayload.self)
            case .server(let server): try await ServerRename.tab(tab, to: title, through: server)
            }
        }
    }

    struct Close: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Close a tab. Refuses when something in it is running, or it is the window's last.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "A tab address like w1.t3. This pane's tab by default. Required outside a pane.")
        var tab: String?

        @Flag(help: "Close it anyway.")
        var force = false

        func run() async throws {
            switch try VerbRoute.pick(connection) {
            case .app(let client):
                _ = try client.send(.tabClose, ControlArgs(tab: tab, force: force), expecting: NoPayload.self)
            case .server(let server):
                try await server.call { connection in
                    let layout = try await ServerLayout.read(connection, caller: server.caller, offline: true)
                    try await ServerClose.tab(tab, in: layout).run(
                        on: connection, in: layout, force: force)
                }
            }
        }
    }
}
