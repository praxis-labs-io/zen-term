/// The order `workspace.move` left a machine's workspaces in, top first, and the window that holds them.
public struct WorkspaceMoveResult: ControlPayload, Equatable {
    public struct Entry: Codable, Equatable, Sendable {
        public let title: String
        public let folder: String
        /// Set on a worktree, which moves with its parent folder's workspace.
        public let worktree: ListResult.Worktree?

        public init(title: String, folder: String, worktree: ListResult.Worktree? = nil) {
            self.title = title
            self.folder = folder
            self.worktree = worktree
        }
    }

    public let window: String
    /// The machine's name, nil for this Mac.
    public let machine: String?
    public let workspaces: [Entry]

    public init(window: String, machine: String?, workspaces: [Entry]) {
        self.window = window
        self.machine = machine
        self.workspaces = workspaces
    }
}
