import Foundation

// `git worktree list --porcelain -z` output as git writes it: every field ends in NUL, and every record in one more.
public enum WorktreePorcelain {
    public static let argv = ["git", "worktree", "list", "--porcelain", "-z"]

    public static func record(_ path: URL, head: String, branch: String?, _ extra: String...) -> [String] {
        ["worktree \(path.path)", "HEAD \(head)"] + [branch.map { "branch refs/heads/\($0)" } ?? "detached"] + extra
    }

    public static func listing(_ records: [[String]]) -> String {
        records.map { $0.map { $0 + "\0" }.joined() + "\0" }.joined()
    }
}
