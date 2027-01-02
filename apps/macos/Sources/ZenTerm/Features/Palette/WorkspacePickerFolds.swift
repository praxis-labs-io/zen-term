import Foundation

// Which workspaces show their closed worktrees, for as long as one picker is open.
struct WorkspacePickerFolds {
    private var unfolded: Set<URL> = []
    private var query: String?
    private var choicesInQuery: [URL: Bool] = [:]

    mutating func follow(query: String?) {
        guard query != self.query else { return }
        self.query = query
        choicesInQuery = [:]
    }

    mutating func toggle(_ fold: WorkspacePickerList.Fold) {
        if query != nil {
            choicesInQuery[fold.workspace] = !fold.isUnfolded
        } else if fold.isUnfolded {
            unfolded.remove(fold.workspace)
        } else {
            unfolded.insert(fold.workspace)
        }
    }

    // A search unfolds a workspace to the worktrees it matches, until the user folds it.
    func isUnfolded(_ workspace: URL, searchMatches: Bool?) -> Bool {
        guard let searchMatches else { return unfolded.contains(workspace) }
        return choicesInQuery[workspace] ?? searchMatches
    }
}
