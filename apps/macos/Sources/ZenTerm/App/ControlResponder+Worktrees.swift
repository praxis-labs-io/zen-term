import ControlProtocol
import Foundation
import WorktreeKit

extension ControlResponder {
    func openWorktree(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let path = request.args.path, path.hasPrefix("/") else {
            return reply(.failure(ControlError(.badRequest, "worktree.open needs the worktree's absolute path.")))
        }
        guard let parent = request.args.workspace, parent.hasPrefix("/") else {
            return reply(.failure(ControlError(.badRequest, "worktree.open needs its workspace's absolute folder.")))
        }
        loadWorkspaces { entries in
            guard let entry = entries.first(where: { Self.names($0, parent) }) else {
                return reply(.failure(ControlError(.notFound, "\(parent) is not in the workspaces file.")))
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Self.worktree(at: path, of: entry)
                DispatchQueue.main.async {
                    switch found {
                    case .success(let (worktree, repoRoot)):
                        reply(show(worktree, of: entry, repoRoot: repoRoot, for: request))
                    case .failure(let error): reply(.failure(error))
                    }
                }
            }
        }
    }

    private nonisolated static func worktree(at path: String, of entry: Workspace)
        -> Result<(Worktree, URL?), ControlError>
    {
        let listed: [Worktree]
        do {
            listed = try WorktreeStore.list(in: entry.path, on: .thisMac, pruning: false)
        } catch {
            return .failure(ControlError(.failed, error.localizedDescription))
        }
        let wanted = FolderSpelling.resolvedFolder(URL(fileURLWithPath: path))
        guard let worktree = listed.first(where: { FolderSpelling.resolvedFolder($0.path) == wanted }) else {
            return .failure(ControlError(.notFound, "\(entry.title) has no worktree at \(path)."))
        }
        guard case .repo(let facts) = GitRepo.probe(at: entry.path, on: .thisMac) else {
            return .success((worktree, nil))
        }
        return .success((worktree, facts.root))
    }

    private func show(_ worktree: Worktree, of entry: Workspace, repoRoot: URL?, for request: ControlRequest)
        -> ControlReply
    {
        let path = worktree.path.path
        if let removing = removalUnderway(worktree.path) { return .failure(removing) }
        let opened = RepoPickerOverlay.workspace(for: worktree, parent: entry, repoRoot: repoRoot)
        let origin = WorktreeOrigin(parent: entry, worktree: worktree)
        if let place = openPlace(of: opened) { return .success(present(place, focus: request.args.focus)) }
        switch workspace(at: opened.path.path) {
        case .success(let place): return .success(present(place, focus: request.args.focus))
        case .failure(let error) where error.code != .notFound: return .failure(error)
        case .failure: break
        }
        guard let place = open(opened, origin: origin, for: request) else {
            return .failure(ControlError(.failed, "The worktree is at \(path), but no window is open to show it."))
        }
        return .success(present(place, focus: request.args.focus))
    }

    private func open(_ workspace: Workspace, origin: WorktreeOrigin, for request: ControlRequest) -> WorkspacePlace? {
        let holder = windows().first { $0.holdsWorkspace(at: origin.parent.path) }
        guard let window = holder ?? (try? caller(request).get().window) ?? keyWindow() else { return nil }
        let id = window.workspacesCoordinator.openConfiguredWorkspace(workspace, origin: origin)
        return WorkspacePlace(window: window, id: id)
    }

    private func removalUnderway(_ folder: URL) -> ControlError? {
        guard worktreeRemovals.isRemoving(folder) else { return nil }
        let removing = WorktreeStore.WorktreeError.alreadyRemoving(folder.lastPathComponent).localizedDescription
        return ControlError(.failed, removing)
    }

    // A dry run answers what closing the worktree's tabs would stop as a refusal, and closes nothing.
    func closeWorktree(_ request: ControlRequest) -> ControlReply {
        guard let path = request.args.path, path.hasPrefix("/") else {
            return .failure(ControlError(.badRequest, "worktree.close needs the worktree's absolute path."))
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        if let removing = removalUnderway(folder) { return .failure(removing) }
        guard request.args.dryRun == true else {
            worktreeRemovals.removedElsewhere(folder)
            return .success(NoPayload())
        }
        let stakes = windows().map { $0.closeStakes(atPath: folder) }
        let closesWindow = stakes.contains(where: \.stakes.closesWindow)
        guard closesWindow || stakes.contains(where: \.stakes.isRunning) else { return .success(NoPayload()) }
        let details = ControlError.Details(
            panes: stakes.flatMap(\.panes), floats: stakes.flatMap(\.floats), closesWindow: closesWindow, files: nil,
            lostCommits: nil)
        return .failure(
            ControlError(
                .refused, "Removing \(folder.lastPathComponent) would close tabs that are in use.", details: details))
    }
}
