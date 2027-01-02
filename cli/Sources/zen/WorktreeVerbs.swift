import ControlProtocol
import Foundation
import ServerKit
import WorktreeKit

// The worktree verbs, run in this process on the machine zen runs on: git and the carry here, the layout through
// this machine's server. Only showing a worktree needs the app.
struct WorktreeVerbs {
    let parent: WorktreeParent

    static func here() -> WorktreeVerbs { WorktreeVerbs(parent: .reading(through: MachineServer.resolve())) }

    enum Target: Equatable, Sendable {
        case path(String)
        case name(String)

        init(_ text: String, in cwd: String) {
            self = CommandPath.looksLikePath(text) ? .path(CommandPath.absolute(text, in: cwd)) : .name(text)
        }

        var missing: String {
            switch self {
            case .path(let path): return "at \(path)"
            case .name(let name): return "on a branch or in a folder named \(name)"
            }
        }

        var text: String {
            switch self {
            case .path(let text), .name(let text): return text
            }
        }
    }

    func list(workspace: String?, cwd: String) async throws(ZenFailure) -> WorktreeListResult {
        let entry = try await parent.entry(workspace, holding: URL(fileURLWithPath: cwd, isDirectory: true))
        let listed = try await WorktreeGit.run { try WorktreeStore.list(in: entry.path, on: .thisMac, pruning: false) }
        return WorktreeListResult(worktrees: listed.map(Self.listing))
    }

    func create(_ request: WorktreeStore.Request, workspace: String?, cwd: String) async throws(ZenFailure)
        -> (entry: Workspace, made: WorktreeStore.Made)
    {
        let entry = try await parent.entry(workspace, holding: URL(fileURLWithPath: cwd, isDirectory: true))
        let made = try await WorktreeGit.run {
            try WorktreeStore.make(request, from: entry, repo: entry.path, on: .thisMac)
        }
        return (entry, made)
    }

    func existing(_ target: Target, workspace: String?, cwd: String) async throws(ZenFailure)
        -> (entry: Workspace, worktree: Worktree)
    {
        let (entry, found) = try await find(target, workspace: workspace, cwd: cwd)
        guard let found else {
            throw Self.notFound(target, in: entry, advice: " Make one with `zen worktree create <branch>`.")
        }
        return (entry, found)
    }

    // Refused unless forced over what it would lose or stop; a locked worktree is refused even then. With an app
    // answering, the app counts and closes the worktree's tabs, as it does for a close; else this machine's server.
    func remove(_ target: Target, workspace: String?, cwd: String, force: Bool, through route: VerbRoute)
        async throws(ZenFailure)
    {
        let (entry, worktree, state) = try await removable(target, workspace: workspace, cwd: cwd)
        switch route {
        case .app(let app):
            let closing = try Self.closing(worktree, asking: app)
            let removal = WorktreeRemoval(worktree: worktree, state: state, closing: closing)
            if !force, let refusal = removal.refusal { throw ServerLayout.failure(refusal) }
            try await WorktreeGit.run { try WorktreeStore.remove(worktree, in: entry.path, on: .thisMac) }
            try Self.closingTabs(of: worktree) { () throws(ZenFailure) in
                _ = try app.send(.worktreeClose, ControlArgs(path: worktree.path.path), expecting: NoPayload.self)
            }
        case .server(let server):
            try await server.call { connection in
                let layout = try await ServerLayout.read(connection, caller: server.caller, offline: true)
                let close = try WorktreeRemoval.close(worktree, in: layout)
                try close.check(in: layout, force: true)
                let removal = WorktreeRemoval(
                    worktree: worktree, state: state, closing: WorktreeRemoval.closing(close))
                if !force, let refusal = removal.refusal { throw ServerLayout.failure(refusal) }
                try await WorktreeGit.run { try WorktreeStore.remove(worktree, in: entry.path, on: .thisMac) }
                do {
                    try await close.run(on: connection, in: layout, force: true)
                } catch {
                    throw Self.tabsLeftOpen(of: worktree, MachineServer.failure(error))
                }
            }
        }
    }

    private static func closingTabs(of worktree: Worktree, _ close: () throws(ZenFailure) -> Void) throws(ZenFailure) {
        do { try close() } catch { throw tabsLeftOpen(of: worktree, error) }
    }

    private static func tabsLeftOpen(of worktree: Worktree, _ failure: ZenFailure) -> ZenFailure {
        ZenFailure(
            exitCode: failure.exitCode,
            message:
                "Removed the worktree at \(worktree.path.path), but closing its tabs didn't finish: \(failure.message)")
    }

    // The app's dry run answers a refusal carrying what closing the tabs would stop, or nothing when it stops nothing.
    private static func closing(_ worktree: Worktree, asking app: ControlClient) throws(ZenFailure)
        -> ControlError.Details
    {
        let none = ControlError.Details(panes: [], floats: [], closesWindow: false, files: nil, lostCommits: nil)
        let args = ControlArgs(path: worktree.path.path, dryRun: true)
        switch try app.answer(.worktreeClose, args, expecting: NoPayload.self) {
        case .success: return none
        case .failure(let refused) where refused.code == .refused: return refused.details ?? none
        case .failure(let error): throw ServerLayout.failure(error)
        }
    }

    // The worktree a remove names, read from git alone: the server and the app are not asked.
    func removable(_ target: Target, workspace: String?, cwd: String) async throws(ZenFailure)
        -> (entry: Workspace, worktree: Worktree, state: WorktreeState?)
    {
        let (entry, found) = try await find(target, workspace: workspace, cwd: cwd)
        guard let worktree = found else { throw Self.notFound(target, in: entry) }
        let state = try await WorktreeGit.run {
            WorktreeStore.state(at: worktree.path, on: .thisMac, countingLostCommits: true)
        }
        guard !worktree.isLocked else {
            throw ServerLayout.failure(
                .refused, WorktreeStore.WorktreeError.isLocked(worktree.path).localizedDescription)
        }
        return (entry, worktree, state)
    }

    private func find(_ target: Target, workspace: String?, cwd: String) async throws(ZenFailure)
        -> (entry: Workspace, worktree: Worktree?)
    {
        let folder: String = if case .path(let path) = target { path } else { cwd }
        let entry = try await parent.entry(workspace, holding: URL(fileURLWithPath: folder, isDirectory: true))
        return (entry, try await WorktreeGit.run { try Self.find(target, in: entry) })
    }

    private static func notFound(_ target: Target, in entry: Workspace, advice: String = "") -> ZenFailure {
        ServerLayout.failure(.notFound, "\(entry.title) has no worktree \(target.missing).\(advice)")
    }

    private static func find(_ target: Target, in entry: Workspace) throws -> Worktree? {
        let listed = try WorktreeStore.list(in: entry.path, on: .thisMac, pruning: false)
        let matches: [Worktree]
        switch target {
        case .name(let name):
            let onBranch = listed.filter { $0.branch == name }
            matches = onBranch.isEmpty ? listed.filter { $0.path.lastPathComponent == name } : onBranch
        case .path(let path):
            let wanted = FolderSpelling.resolvedFolder(URL(fileURLWithPath: path))
            matches = listed.filter { FolderSpelling.resolvedFolder($0.path) == wanted }
        }
        guard matches.count < 2 else {
            let folders = matches.map(\.path.path).joined(separator: ", ")
            throw ServerLayout.failure(.ambiguous, "\(target.text) names \(matches.count) worktrees: \(folders).")
        }
        return matches.first
    }

    private static func listing(_ worktree: Worktree) -> WorktreeListResult.Worktree {
        WorktreeListResult.Worktree(
            path: worktree.path.path, branch: worktree.branch, head: worktree.head, locked: worktree.isLocked)
    }
}
