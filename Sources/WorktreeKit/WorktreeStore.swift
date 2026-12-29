import Digests
import Foundation

#if canImport(ZenTermCore)
    internal import ZenTermCore
#endif

public nonisolated struct Worktree: Equatable, Sendable {
    public let path: URL
    public let branch: String?
    public let head: String
    public let isLocked: Bool

    public init(path: URL, branch: String?, head: String, isLocked: Bool) {
        self.path = path
        self.branch = branch
        self.head = head
        self.isLocked = isLocked
    }

    public var name: String { branch ?? String(head.prefix(7)) }
}

public nonisolated struct WorktreeListing: Equatable, Sendable {
    public let commonDir: URL?
    public let worktrees: [Worktree]

    public init(commonDir: URL?, worktrees: [Worktree]) {
        self.commonDir = commonDir
        self.worktrees = worktrees
    }
}

public nonisolated struct WorktreeState: Equatable, Sendable {
    public let files: [WorktreeFileChange]
    public let lostCommits: Int

    public init(files: [WorktreeFileChange], lostCommits: Int) {
        self.files = files
        self.lostCommits = lostCommits
    }

    public var uncommitted: Int { files.count }
    public var isClean: Bool { files.isEmpty && lostCommits == 0 }
}

/// Every call blocks on git, so callers run them off-main.
public nonisolated enum WorktreeStore {
    public enum Base: Equatable, Sendable {
        case defaultBranch
        case currentCheckout
        case ref(String)
    }

    public enum Holder: Equatable, Sendable {
        case mainCheckout(URL)
        case worktree(URL)
    }

    public enum WorktreeError: Error, LocalizedError, Equatable, Sendable {
        case notARepo(URL)
        case unbornHead(URL)
        case invalidBranchName(String)
        case baseNotThere(String)
        case branchExists(String)
        case branchNotThere(String)
        case branchInWorktree(String, at: URL)
        case branchInMainCheckout(String, uncommitted: Int)
        case defaultBranchInWorktree(String, defaultBranch: String)
        case noFallbackBranch(String)
        case mainCheckoutOnDefaultBranch(String)
        case destinationExists(URL, branch: String?)
        case isLocked(URL)
        case alreadyRemoving(String)
        case gitFailed(GitCommand.Failure)
        case rollbackIncomplete(cause: String, leftBehind: [String])
        case homeUnknown
        case commandFailed(String, stderr: String)

        public var errorDescription: String? {
            switch self {
            case .notARepo(let url):
                return "\(url.lastPathComponent) is not a git repository."
            case .unbornHead(let url):
                return "\(url.lastPathComponent) has no commits yet, so there is nothing to branch from."
            case .invalidBranchName(let branch):
                return "\(branch) is not a branch name git will take."
            case .baseNotThere(let base):
                return "\(base) is not a branch or commit in this repository."
            case .branchExists(let branch):
                return "A branch named \(branch) already exists."
            case .branchNotThere(let branch):
                return "\(branch) is no longer a branch in this repository."
            case .branchInWorktree(let branch, let path):
                return "\(branch) already has a worktree at \(path.path)."
            case .branchInMainCheckout(let branch, let uncommitted):
                guard uncommitted > 0 else {
                    return "Your main checkout is on \(branch), and what it holds could not be read."
                }
                let files = "\(uncommitted) uncommitted file\(uncommitted == 1 ? "" : "s")"
                return "Your main checkout is on \(branch) and has \(files). Commit or stash them first."
            case .noFallbackBranch(let branch):
                return
                    "Your main checkout is on \(branch), and this repository has no default branch for it to move to."
            case .mainCheckoutOnDefaultBranch(let branch):
                return "Your main checkout is on \(branch), which is the default branch, so it cannot move off it."
            case .defaultBranchInWorktree(let branch, let base):
                return
                    "Your main checkout is on \(branch), and \(base) already has a worktree, so there is nowhere to move it."
            case .destinationExists(let url, let branch):
                guard let branch else {
                    return "\(url.lastPathComponent) is already a folder in the worktrees directory."
                }
                return "A worktree for \(branch) already uses that folder name."
            case .isLocked(let url):
                return "\(url.lastPathComponent) is locked. Unlock it before removing it."
            case .alreadyRemoving(let name):
                return "\(name) is already being removed."
            case .gitFailed(let failure):
                return failure.errorDescription
            case .homeUnknown:
                return "The home folder on that machine could not be read, so the worktree has nowhere to go."
            case .commandFailed(let program, let stderr):
                return stderr.isEmpty ? "\(program) failed." : stderr
            case .rollbackIncomplete(let cause, let leftBehind):
                return "\(cause) Cleaning up left \(sentenceList(leftBehind)) behind."
            }
        }

        private func sentenceList(_ items: [String]) -> String {
            guard let last = items.last else { return "nothing" }
            guard items.count > 1 else { return last }
            return items.dropLast().joined(separator: ", ") + " and " + last
        }
    }

    #if DEBUG
        public static var rootOverrideForTesting: URL?

        public static var isRemovedOverrideForTesting: ((URL) -> Bool)?
    #endif

    public static func root(on machine: Machine) -> URL? {
        #if DEBUG
            if let rootOverrideForTesting { return rootOverrideForTesting }
        #endif
        return MachineCommand.home(of: machine).flatMap(zenTermHome)?
            .appendingPathComponent("worktrees", isDirectory: true)
    }

    private static func zenTermHome(under home: URL) -> URL? {
        #if canImport(ZenTermCore)
            zentermHome(home: home.path).map { URL(fileURLWithPath: $0, isDirectory: true) }
        #else
            home.path.hasPrefix("/") ? home.appendingPathComponent(".zenterm", isDirectory: true) : nil
        #endif
    }

    // A git failure throws its own error, so a timeout or an unreachable machine never reads as no repository.
    private static func requireRepo(_ repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) throws {
        switch GitRepo.probe(at: repo, on: machine, gate: gate) {
        case .repo: return
        case .notARepo: throw WorktreeError.notARepo(repo)
        case .failed(let error): throw error
        }
    }

    /// The picker passes `pruning: false`: a prune is final, and a moved worktree loses `git worktree repair`.
    public static func list(
        in repo: URL, on machine: Machine, pruning: Bool = true, gate: Subprocess.LaunchGate? = nil
    ) throws -> [Worktree] {
        try requireRepo(repo, on: machine, gate: gate)
        let listing = try porcelain(in: repo, on: machine, gate: gate)
        if pruning, shouldPrune(listing, on: machine) {
            _ = try? git(["worktree", "prune"], in: repo, on: machine, gate: gate)
        }
        let main = mainPath(in: listing)
        return parse(listing).filter { $0.path != main }
    }

    /// Nil when git fails, never a zero that would read as clean.
    public static func state(_ worktree: Worktree, on machine: Machine) -> WorktreeState? {
        state(at: worktree.path, on: machine, countingLostCommits: true)
    }

    public static func state(at checkout: URL, on machine: Machine, countingLostCommits: Bool = false) -> WorktreeState?
    {
        guard let status = try? git(untrackedStatus, in: checkout, on: machine) else { return nil }
        let files = WorktreeFileChange.parse(status)
        guard countingLostCommits else { return WorktreeState(files: files, lostCommits: 0) }
        guard let listing = try? porcelain(in: checkout, on: machine),
            let counted = try? git(
                ["rev-list", "--count", "HEAD", "--not", "--glob=refs/*"] + heads(in: listing, besides: checkout),
                in: checkout, on: machine),
            let commits = Int(counted)
        else { return nil }
        return WorktreeState(files: files, lostCommits: commits)
    }

    private static func heads(in listing: String, besides checkout: URL) -> [String] {
        let own = checkout.resolvingSymlinksInPath().standardizedFileURL
        return parse(listing)
            .filter { $0.path.resolvingSymlinksInPath().standardizedFileURL != own && !$0.head.isEmpty }
            .map(\.head)
    }

    private static let untrackedStatus = ["status", "--porcelain=v2", "--untracked-files=all", "-z"]

    public static func commonDir(of repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) -> URL? {
        guard let answer = try? git(["rev-parse", "--git-common-dir"], in: repo, on: machine, gate: gate),
            !answer.isEmpty
        else { return nil }
        let url = answer.hasPrefix("/") ? URL(fileURLWithPath: answer) : repo.appendingPathComponent(answer)
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    public struct CreateOptions: Equatable, Sendable {
        public let branches: Set<String>
        public let defaultBase: String?
        public let currentBranch: String?
        public let holders: [String: Holder]

        public init(branches: Set<String>, defaultBase: String?, currentBranch: String?, holders: [String: Holder]) {
            self.branches = branches
            self.defaultBase = defaultBase
            self.currentBranch = currentBranch
            self.holders = holders
        }
    }

    public static func createOptions(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil)
        -> CreateOptions
    {
        CreateOptions(
            branches: branchNames(in: repo, on: machine, gate: gate),
            defaultBase: defaultBaseName(in: repo, on: machine, gate: gate),
            currentBranch: GitRepo.currentBranch(repo, on: machine, gate: gate),
            holders: holders(in: repo, on: machine, gate: gate))
    }

    public static func holders(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) -> [String:
        Holder]
    {
        guard let listing = try? porcelain(in: repo, on: machine, gate: gate) else { return [:] }
        let main = mainPath(in: listing)
        var holders: [String: Holder] = [:]
        for worktree in parse(listing) {
            guard let branch = worktree.branch else { continue }
            holders[branch] = worktree.path == main ? .mainCheckout(worktree.path) : .worktree(worktree.path)
        }
        return holders
    }

    public static func holder(of branch: String, in repo: URL, on machine: Machine) -> Holder? {
        holders(in: repo, on: machine)[branch]
    }

    public static func branchNames(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) -> Set<String>
    {
        guard
            let output = try? git(
                ["for-each-ref", "--format=%(refname:short)", "refs/heads"], in: repo, on: machine, gate: gate)
        else { return [] }
        return Set(output.split(separator: "\n").map(String.init))
    }

    private static func defaultBaseName(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate?) -> String? {
        guard let base = try? resolveBase(.defaultBranch, in: repo, on: machine, gate: gate) else { return nil }
        return base == "HEAD" ? GitRepo.currentBranch(repo, on: machine, gate: gate) : base
    }

    public static func create(branch: String, base: Base = .defaultBranch, in repo: URL, on machine: Machine) throws
        -> Worktree
    {
        try requireRepo(repo, on: machine)
        guard isUsableBranchName(branch, in: repo, on: machine) else { throw WorktreeError.invalidBranchName(branch) }

        let baseRef = try resolveBase(base, in: repo, on: machine)
        let base0ID = try git(["rev-parse", "\(baseRef)^{commit}"], in: repo, on: machine)

        try claimBranch(branch, at: baseRef, in: repo, on: machine)
        return try addWorktree(
            branch, claim: BranchClaim(name: branch, oid: base0ID), fallbackHead: base0ID, in: repo, on: machine)
    }

    public static func create(existingBranch branch: String, in repo: URL, on machine: Machine) throws -> Worktree {
        try requireRepo(repo, on: machine)
        guard isUsableBranchName(branch, in: repo, on: machine) else { throw WorktreeError.invalidBranchName(branch) }
        guard branchExists(branch, in: repo, on: machine) else { throw WorktreeError.branchNotThere(branch) }

        var move: CheckoutMove?
        switch holder(of: branch, in: repo, on: machine) {
        case .worktree(let path):
            throw WorktreeError.branchInWorktree(branch, at: path)
        case .mainCheckout(let main):
            let uncommitted = state(at: main, on: machine)?.uncommitted
            guard uncommitted == 0 else {
                throw WorktreeError.branchInMainCheckout(branch, uncommitted: uncommitted ?? 0)
            }
            guard let fallback = fallbackBranch(in: repo, on: machine) else {
                throw WorktreeError.noFallbackBranch(branch)
            }
            guard fallback != branch else { throw WorktreeError.mainCheckoutOnDefaultBranch(branch) }
            if case .worktree = holder(of: fallback, in: repo, on: machine) {
                throw WorktreeError.defaultBranchInWorktree(branch, defaultBranch: fallback)
            }
            move = CheckoutMove(checkout: main, from: branch, to: fallback)
        case nil:
            break
        }

        let head = (try? git(["rev-parse", "refs/heads/\(branch)"], in: repo, on: machine)) ?? ""

        return try addWorktree(branch, claim: nil, fallbackHead: head, in: repo, on: machine, move: move)
    }

    private struct BranchClaim {
        let name: String
        let oid: String
    }

    private static func addWorktree(
        _ branch: String, claim: BranchClaim?, fallbackHead: String, in repo: URL, on machine: Machine,
        move: CheckoutMove? = nil
    ) throws -> Worktree {
        guard let worktrees = root(on: machine) else {
            throw takingBack(claim, at: nil, in: repo, on: machine, after: WorktreeError.homeUnknown)
        }
        let parent = worktrees.appendingPathComponent(
            directoryName(for: mainCheckout(of: repo, on: machine)), isDirectory: true)
        let destination = parent.appendingPathComponent(slug(forText: branch), isDirectory: true)

        do {
            try command(["mkdir", "-p", parent.path], on: machine)
            try claimDestination(destination, in: repo, on: machine)
        } catch {
            throw takingBack(claim, at: nil, in: repo, on: machine, after: error)
        }

        do {
            if let move { try git(["checkout", move.to], in: move.checkout, on: machine, bound: .change) }
            try git(["worktree", "add", destination.path, branch], in: repo, on: machine, bound: .change)
        } catch {
            throw takingBack(claim, at: destination, undoing: move, in: repo, on: machine, after: error)
        }

        let head = (try? git(["rev-parse", "HEAD"], in: destination, on: machine)) ?? fallbackHead
        return Worktree(
            path: destination.standardizedFileURL, branch: branch, head: head, isLocked: false)
    }

    private static func fallbackBranch(in repo: URL, on machine: Machine) -> String? {
        guard let base = try? resolveBase(.defaultBranch, in: repo, on: machine) else { return nil }
        let local = base.hasPrefix("origin/") ? String(base.dropFirst("origin/".count)) : base
        guard local != "HEAD", branchExists(local, in: repo, on: machine) else { return nil }
        return local
    }

    /// `--no-track`: an upstream named differently makes `push.default=simple` refuse the first push.
    private static func claimBranch(_ branch: String, at baseRef: String, in repo: URL, on machine: Machine) throws {
        do {
            try git(["branch", "--no-track", "--", branch, baseRef], in: repo, on: machine, bound: .change)
        } catch {
            throw branchExists(branch, in: repo, on: machine) ? WorktreeError.branchExists(branch) : error
        }
    }

    private static func claimDestination(_ destination: URL, in repo: URL, on machine: Machine) throws {
        do {
            try command(["mkdir", destination.path], on: machine)
        } catch {
            guard MachineCommand.fileExists(destination, on: machine) == true else { throw error }
            throw WorktreeError.destinationExists(
                destination, branch: branchHolding(destination, in: repo, on: machine))
        }
    }

    private struct CheckoutMove {
        let checkout: URL
        let from: String
        let to: String
    }

    private static func takingBack(
        _ claim: BranchClaim?, at destination: URL?, undoing move: CheckoutMove? = nil,
        in repo: URL, on machine: Machine, after cause: Error
    ) -> Error {
        let bound: GitCommand.Bound = cause is GitCommand.TimedOut ? .read : .change
        var leftBehind = rollback(claim, at: destination, in: repo, on: machine, bound: bound)
        if let move, (try? git(["checkout", move.from], in: move.checkout, on: machine, bound: bound)) == nil {
            leftBehind.append("your main checkout on \(move.to)")
        }
        guard leftBehind.isEmpty else {
            return WorktreeError.rollbackIncomplete(
                cause: cause.localizedDescription, leftBehind: leftBehind)
        }
        return cause
    }

    /// Unregisters the worktree first: git won't delete a branch still registered to one.
    private static func rollback(
        _ claim: BranchClaim?, at destination: URL?, in repo: URL, on machine: Machine, bound: GitCommand.Bound
    ) -> [String] {
        var leftBehind: [String] = []
        if let destination {
            _ = try? git(["worktree", "remove", "--force", destination.path], in: repo, on: machine, bound: bound)
            _ = try? command(["rm", "-rf", destination.path], on: machine)
            _ = try? git(["worktree", "prune"], in: repo, on: machine)
            if MachineCommand.fileExists(destination, on: machine) != false {
                leftBehind.append("the folder \(destination.lastPathComponent)")
            }
        }
        guard let claim, branchExists(claim.name, in: repo, on: machine) else { return leftBehind }

        let unmoved =
            (try? git(["rev-parse", "--verify", "refs/heads/\(claim.name)"], in: repo, on: machine))
            == claim.oid
        if unmoved, (try? git(["branch", "-D", "--", claim.name], in: repo, on: machine)) != nil { return leftBehind }
        leftBehind.append("the branch \(claim.name)")
        return leftBehind
    }

    public static func isRemoved(at root: URL, on machine: Machine) -> Bool {
        return isOnAPresentVolume(root, on: machine)
            && MachineCommand.fileExists(root.appendingPathComponent(".git"), on: machine) == false
    }

    /// `--force` always: carried files are untracked and git refuses them without it.
    public static func remove(_ worktree: Worktree, in repo: URL, on machine: Machine) throws {
        guard !worktree.isLocked else { throw WorktreeError.isLocked(worktree.path) }
        if machine == .thisMac { WorktreeServerSessions.end(in: worktree.path) }
        try git(["worktree", "remove", "--force", worktree.path.path], in: repo, on: machine, bound: .change)
    }

    public static func directoryName(for repo: URL) -> String {
        "\(slug(forText: repo.standardizedFileURL.lastPathComponent))-\(digest(of: repo))"
    }

    public static func slug(forText text: String) -> String {
        let kept = text.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character : "-"
        }
        let collapsed = String(kept).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "worktree" : collapsed.lowercased()
    }

    private static func digest(of path: URL) -> String {
        let data = Data(path.standardizedFileURL.path.utf8)
        return SHA256Digest(data).hex(prefix: 4)
    }

    /// Refuses when a prunable path is on an unmounted volume: `worktree repair` can't undo a prune.
    public static func shouldPrune(_ listing: String, on machine: Machine) -> Bool {
        let prunable = prunablePaths(in: listing)
        return !prunable.isEmpty && prunable.allSatisfy { isOnAPresentVolume($0, on: machine) }
    }

    public static func isOnAPresentVolume(_ path: URL, on machine: Machine) -> Bool {
        let parts = path.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return true }
        return MachineCommand.fileExists(URL(fileURLWithPath: "/Volumes/\(parts[2])"), on: machine) == true
    }

    private static func prunablePaths(in listing: String) -> [URL] {
        records(in: listing)
            .filter { $0.contains { $0.hasPrefix("prunable") } }
            .compactMap(worktreePath(in:))
    }

    /// Git's first record, since a submodule's common dir sits inside `.git/modules`, not a checkout.
    private static func mainCheckout(of repo: URL, on machine: Machine) -> URL {
        return (try? porcelain(in: repo, on: machine)).flatMap(mainPath(in:)) ?? repo.standardizedFileURL
    }

    public static func checkouts(of repo: URL, on machine: Machine) -> [URL] {
        guard let listing = try? porcelain(in: repo, on: machine) else { return [] }
        return records(in: listing).compactMap(worktreePath(in:))
    }

    private static func mainPath(in listing: String) -> URL? {
        records(in: listing).first.flatMap(worktreePath(in:))
    }

    private static func branchHolding(_ destination: URL, in repo: URL, on machine: Machine) -> String? {
        guard let listing = try? porcelain(in: repo, on: machine) else { return nil }
        return parse(listing).first { $0.path == destination.standardizedFileURL }?.branch
    }

    /// `-z`: git escapes a lock reason but never the path, so a newline would split a record.
    private static func porcelain(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) throws
        -> String
    {
        try git(["worktree", "list", "--porcelain", "-z"], in: repo, on: machine, gate: gate)
    }

    private static func records(in listing: String) -> [[Substring]] {
        listing.components(separatedBy: "\0\0").map { $0.split(separator: "\0") }
    }

    private static func worktreePath(in record: [Substring]) -> URL? {
        record.first { $0.hasPrefix("worktree ") }
            .map { URL(fileURLWithPath: String($0.dropFirst("worktree ".count))).standardizedFileURL }
    }

    private static func parse(_ listing: String) -> [Worktree] {
        records(in: listing).compactMap { record in
            var path: URL?
            var head: String?
            var branch: String?
            var locked = false
            for line in record {
                let parts = line.split(separator: " ", maxSplits: 1)
                guard let key = parts.first else { continue }
                let value = parts.count > 1 ? String(parts[1]) : ""
                switch key {
                case "worktree": path = URL(fileURLWithPath: value).standardizedFileURL
                case "HEAD": head = value
                case "branch": branch = shortBranch(value)
                case "locked": locked = true
                case "prunable", "bare": return nil
                default: continue
                }
            }
            guard let path, let head else { return nil }
            return Worktree(path: path, branch: branch, head: head, isLocked: locked)
        }
    }

    private static func shortBranch(_ ref: String) -> String {
        ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
    }

    /// Verifies `origin/HEAD`'s target: `symbolic-ref` succeeds even when that remote branch is gone.
    private static func resolveBase(
        _ base: Base, in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil
    ) throws -> String {
        switch base {
        case .defaultBranch: break
        case .currentCheckout: return try verifiedHead(in: repo, on: machine, gate: gate)
        case .ref(let ref): return try verifiedCommit(ref, in: repo, on: machine)
        }
        if let head = try? git(
            ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: repo, on: machine, gate: gate),
            !head.isEmpty,
            (try? git(["rev-parse", "--verify", "--quiet", "\(head)^{commit}"], in: repo, on: machine, gate: gate))
                != nil
        {
            return head
        }
        if (try? git(["rev-parse", "--verify", "--quiet", "origin/main"], in: repo, on: machine, gate: gate)) != nil {
            return "origin/main"
        }
        return try verifiedHead(in: repo, on: machine, gate: gate)
    }

    private static func verifiedHead(in repo: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) throws
        -> String
    {
        guard (try? git(["rev-parse", "--verify", "--quiet", "HEAD"], in: repo, on: machine, gate: gate)) != nil else {
            throw WorktreeError.unbornHead(repo)
        }
        return "HEAD"
    }

    /// Rejects a leading dash, which `rev-parse` reads as an option, and peels a tag: rollback matches the branch to a commit.
    private static func verifiedCommit(_ ref: String, in repo: URL, on machine: Machine) throws -> String {
        guard !ref.isEmpty, !ref.hasPrefix("-"),
            let commit = try? git(["rev-parse", "--verify", "--quiet", "\(ref)^{commit}"], in: repo, on: machine),
            !commit.isEmpty
        else { throw WorktreeError.baseNotThere(ref) }
        return commit
    }

    /// Rejects a leading dash: `refs/heads/-m` is valid, and `worktree add -b -m` renames the current branch.
    private static func isUsableBranchName(_ branch: String, in repo: URL, on machine: Machine) -> Bool {
        guard !branch.isEmpty, !branch.hasPrefix("-") else { return false }
        return (try? git(["check-ref-format", "refs/heads/\(branch)"], in: repo, on: machine)) != nil
    }

    private static func branchExists(_ branch: String, in repo: URL, on machine: Machine) -> Bool {
        (try? git(["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"], in: repo, on: machine)) != nil
    }

    private static let fileCommandTimeout: TimeInterval = 30

    private static func command(_ argv: [String], on machine: Machine) throws {
        let output = try MachineCommand.run(argv, in: nil, on: machine, timeout: fileCommandTimeout).get()
        guard output.status == 0 else { throw WorktreeError.commandFailed(argv[0], stderr: output.stderr) }
    }

    @discardableResult
    private static func git(
        _ args: [String], in dir: URL, on machine: Machine, bound: GitCommand.Bound = .read,
        gate: Subprocess.LaunchGate? = nil
    ) throws -> String {
        switch GitCommand.run(args, in: dir, on: machine, bound: bound, gate: gate) {
        case .success(let output): return output
        case .failure(let error):
            throw (error as? GitCommand.Failure).map(WorktreeError.gitFailed) ?? error
        }
    }
}
