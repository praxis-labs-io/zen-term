import Foundation

extension WorktreeStore {
    /// A worktree to make: a new branch from a base, or a branch that already exists.
    public enum Request: Equatable, Sendable {
        case newBranch(String, Base)
        case existingBranch(String)

        public var branch: String {
            switch self {
            case .newBranch(let branch, _): branch
            case .existingBranch(let branch): branch
            }
        }
    }

    /// A worktree `make` made, the root of the repo it belongs to, and what its carry copied.
    public struct Made: Equatable, Sendable {
        public let worktree: Worktree
        public let repoRoot: URL?
        public let carry: CarryReport

        public init(worktree: Worktree, repoRoot: URL?, carry: CarryReport) {
            self.worktree = worktree
            self.repoRoot = repoRoot
            self.carry = carry
        }
    }

    /// Makes the worktree `request` asks for in `repo`, then copies `workspace`'s carry into it, calling `onEntry` with
    /// each entry as it copies. Blocks on git and the copy. Throws the store's error, and nothing is left made.
    public static func make(
        _ request: Request, from workspace: Workspace, repo: URL, on machine: Machine,
        onEntry: ((String) -> Void)? = nil
    ) throws -> Made {
        let repoRoot: URL?
        switch GitRepo.probe(at: workspace.path, on: machine) {
        case .repo(let facts): repoRoot = facts.root
        case .notARepo: repoRoot = nil
        case .failed(let error): throw error
        }
        let worktree: Worktree
        switch request {
        case .newBranch(let branch, let base):
            worktree = try create(branch: branch, base: base, in: repo, on: machine)
        case .existingBranch(let branch):
            worktree = try create(existingBranch: branch, in: repo, on: machine)
        }
        let carry = WorktreeCarry.copy(
            workspace.carry, from: workspace.path, intoCheckout: worktree.path, repoRoot: repoRoot, on: machine,
            onEntry: onEntry)
        return Made(worktree: worktree, repoRoot: repoRoot, carry: carry)
    }
}
