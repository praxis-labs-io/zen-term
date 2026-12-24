import ArgumentParser
import ControlProtocol
import Foundation
import WorktreeKit

// The worktree verbs run here, on the machine zen runs on: git and the carry in this process, the layout through this
// machine's server. Only open, --open and --focus need the app, to show the worktree.
struct WorktreeCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "worktree", abstract: "List, create, open and remove a workspace's worktrees.",
        subcommands: [List.self, Create.self, Open.self, Remove.self])

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the worktrees of a workspace's repo as JSON.")

        @OptionGroup var connection: ConnectionOptions

        @Option(
            help: "A folder, or a title. By default, the workspace this folder is in, else this pane's.")
        var workspace: String?

        func run() async throws {
            let cwd = FileManager.default.currentDirectoryPath
            let listed = try await WorktreeVerbs.here().list(
                workspace: workspace.map { CommandPath.workspace($0, in: cwd) }, cwd: cwd)
            print(try JSONOutput.text(listed))
        }
    }

    struct Create: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Make a worktree, copy what the workspace carries into it, and print it as JSON. It opens nothing unless --open."
        )

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "The branch to make, or with --existing the branch to check out.")
        var branch: String

        @Option(
            help: "A folder, or a title. By default, the workspace this folder is in, else this pane's.")
        var workspace: String?

        @Option(help: "The branch or commit where a new branch starts. The default branch when omitted.")
        var base: String?

        @Flag(help: "Start a new branch from what the workspace's checkout is on.")
        var current = false

        @Flag(help: "Check out a branch that already exists.")
        var existing = false

        @Flag(help: "Open it as a workspace behind the view. Needs ZenTerm running on this Mac.")
        var open = false

        @Flag(help: "Open it and switch to it. Needs ZenTerm running on this Mac.")
        var focus = false

        func validate() throws {
            if existing, base != nil || current {
                throw ValidationError("--base and --current only apply to a new branch, not --existing.")
            }
            if current, base != nil { throw ValidationError("--base and --current can't be used together.") }
            if base?.isEmpty == true { throw ValidationError("--base is a branch or commit.") }
        }

        var request: WorktreeStore.Request {
            guard !existing else { return .existingBranch(branch) }
            if current { return .newBranch(branch, .currentCheckout) }
            return .newBranch(branch, base.map(WorktreeStore.Base.ref) ?? .defaultBranch)
        }

        func run() async throws {
            let app = open || focus ? try WorktreeCommands.app(connection) : nil
            let cwd = FileManager.default.currentDirectoryPath
            let (entry, made) = try await WorktreeVerbs.here().create(
                request, workspace: workspace.map { CommandPath.workspace($0, in: cwd) }, cwd: cwd)
            let shown = try app.map { app throws(ZenFailure) in
                do throws(ZenFailure) {
                    return try WorktreeCommands.show(made.worktree, of: entry, focus: focus, in: app)
                } catch {
                    let path = made.worktree.path.path
                    throw ZenFailure(
                        exitCode: error.exitCode,
                        message: "Made the worktree at \(path), but couldn't open it: \(error.message)")
                }
            }
            print(try JSONOutput.text(WorktreeCommands.result(made, shown: shown)))
        }
    }

    struct Open: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Open a worktree that exists as a workspace behind the view, or find it already open, and print it as JSON. Needs ZenTerm running on this Mac."
        )

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "Its folder (starting with /, ~ or .), its branch, or its folder's name.")
        var worktree: String

        @Option(
            help: "A folder, or a title. By default, the workspace this folder is in, else this pane's.")
        var workspace: String?

        @Flag(help: "Switch to it.")
        var focus = false

        func run() async throws {
            let app = try WorktreeCommands.app(connection)
            let cwd = FileManager.default.currentDirectoryPath
            let (entry, found) = try await WorktreeVerbs.here().existing(
                WorktreeVerbs.Target(worktree, in: cwd),
                workspace: workspace.map { CommandPath.workspace($0, in: cwd) }, cwd: cwd)
            let shown = try WorktreeCommands.show(found, of: entry, focus: focus, in: app)
            print(try JSONOutput.text(WorktreeCommands.result(found, shown: shown)))
        }
    }

    struct Remove: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Remove a worktree and close its tabs. Refuses when it holds uncommitted files or commits no branch has, or its tabs are running something."
        )

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "Its folder (starting with /, ~ or .), its branch, or its folder's name.")
        var worktree: String

        @Option(
            help: "A folder, or a title. By default, the workspace this folder is in, else this pane's.")
        var workspace: String?

        @Flag(help: "Remove it anyway.")
        var force = false

        func run() async throws {
            let cwd = FileManager.default.currentDirectoryPath
            var route = try VerbRoute.pick(connection)
            if case .app(var app) = route {
                app.replyTimeout = time_t(ControlWire.longestReplyWait)
                route = .app(app)
            }
            try await WorktreeVerbs.here().remove(
                WorktreeVerbs.Target(worktree, in: cwd),
                workspace: workspace.map { CommandPath.workspace($0, in: cwd) },
                cwd: cwd, force: force, through: route)
        }
    }

    // Asked for its view first, so a missing app is refused before git runs.
    private static func app(_ connection: ConnectionOptions) throws -> ControlClient {
        var app = try connection.client(for: .worktreeOpen)
        _ = try app.send(.view, expecting: ViewResult.self)
        app.replyTimeout = time_t(ControlWire.longestReplyWait)
        return app
    }

    static func show(_ worktree: Worktree, of entry: Workspace, focus: Bool, in app: ControlClient)
        throws(ZenFailure) -> WorkspaceResult
    {
        try app.send(
            .worktreeOpen, ControlArgs(workspace: entry.path.path, path: worktree.path.path, focus: focus),
            expecting: WorkspaceResult.self)
    }

    static func result(_ found: Worktree, shown: WorkspaceResult) -> WorktreeResult {
        WorktreeResult(path: found.path.path, window: shown.window, workspace: shown.workspace)
    }

    static func result(_ made: WorktreeStore.Made, shown: WorkspaceResult?) -> WorktreeResult {
        let carry = WorktreeResult.Carry(
            carried: made.carry.carried,
            skipped: made.carry.lost.map { WorktreeResult.Skipped(name: $0.name, reason: $0.reason.explanation) })
        return WorktreeResult(
            path: made.worktree.path.path, carry: carry, window: shown?.window, workspace: shown?.workspace)
    }
}
