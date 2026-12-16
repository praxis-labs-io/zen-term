import Foundation
import WorktreeKit

// What git last said about each configured workspace's worktrees on this Mac, and the reads still running.
final class WorkspacePickerWorktrees {
    enum Read: Equatable {
        case loading
        case failed(String)
        // After a failure, until the retry answers.
        case retrying
    }

    var onAnswer: (URL, Result<WorktreeListing, Error>) -> Void = { _, _ in }

    private let entries: [Workspace]
    private(set) var listings: [URL: WorktreeListing] = [:]
    private(set) var owners: [URL: URL] = [:]
    private var failures: [URL: Read] = [:]
    // One per folder, so a newer read of a folder cancels the older one and its answer never lands late.
    private var running: [URL: GitRepoStatus.RefreshToken] = [:]

    init(entries: [Workspace]) {
        self.entries = entries
        for entry in entries {
            listings[entry.path.standardizedFileURL] = GitRepoStatus.worktrees(entry.path, on: .thisMac)
        }
        refreshOwners()
    }

    // A workspace whose worktrees are listed is absent, even while git reads them again.
    var reads: [URL: Read] {
        var reads = failures
        for path in entries.map(\.path.standardizedFileURL) where reads[path] == nil && listings[path] == nil {
            reads[path] = GitRepoStatus.known(path, on: .thisMac) == false ? nil : .loading
        }
        return reads
    }

    func readAll() {
        for entry in entries { read(entry.path.standardizedFileURL) }
    }

    func retry(_ workspace: URL) {
        failures[workspace] = .retrying
        read(workspace)
    }

    func stop() {
        for token in running.values { token.cancel() }
    }

    private func read(_ workspace: URL) {
        running[workspace]?.cancel()
        running[workspace] = GitRepoStatus.refreshWorktrees([workspace], on: .thisMac) { [weak self] path, answer in
            self?.onAnswer(path, answer)
        }
    }

    // A failure keeps the last listing, so a worktree never leaves the list because git could not answer.
    func record(_ answer: Result<WorktreeListing, Error>, for workspace: URL) {
        switch answer {
        case .success(let listing):
            failures[workspace] = nil
            listings[workspace] = listing
            refreshOwners()
        case .failure(let error):
            failures[workspace] = .failed(error.localizedDescription)
        }
    }

    func drop(_ worktree: URL) {
        for (workspace, listing) in listings {
            listings[workspace] = WorktreeListing(
                commonDir: listing.commonDir,
                worktrees: listing.worktrees.filter { $0.path.standardizedFileURL != worktree })
        }
        refreshOwners()
    }

    private func refreshOwners() {
        owners = WorkspacePickerList.owners(among: entries, listings: listings)
    }

    // An open worktree keeps no `Worktree` of its own, so its row resolves back through the listings.
    func worktree(of running: RunningWorkspace) -> (worktree: Worktree, parent: Workspace)? {
        guard running.machine == nil else { return nil }
        let target = running.folder.standardizedFileURL
        for workspace in entries {
            guard let listing = listings[workspace.path.standardizedFileURL] else { continue }
            for worktree in listing.worktrees {
                if worktree.path.standardizedFileURL == target { return (worktree, workspace) }
                if WorkspacePickerList.mirror(of: workspace, in: worktree) == target { return (worktree, workspace) }
            }
        }
        return nil
    }
}
