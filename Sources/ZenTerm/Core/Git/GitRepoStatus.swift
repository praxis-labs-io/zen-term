import Foundation

enum GitRepoStatus {
    private struct Status {
        var isRepo = false
        var repoRoot: URL?
        var branch: String?
        var churn: GitChurn?
        var head: URL?
        var headStamp: Date?
        var probedAt: Date?
    }

    private struct Key: Hashable {
        let machine: Machine
        let folder: URL

        init(_ folder: URL, on machine: Machine) {
            self.machine = machine
            self.folder = folder.standardizedFileURL
        }
    }

    private static var cache: [Key: Status] = [:]
    private static var listings: [Key: WorktreeListing] = [:]
    // Probes run four at a time, so an older one can answer after the probe or removal that superseded it.
    private static var listingProbes: [Key: Int] = [:]

    /// Per caller, because two windows' pickers share the queue and a global cancel drops the other's answers.
    final class RefreshToken {
        fileprivate(set) var isCancelled = false
        fileprivate var operations: [Operation] = []

        func cancel() {
            isCancelled = true
            for operation in operations { operation.cancel() }
        }
    }

    static func known(_ dir: URL, on machine: Machine) -> Bool? { cache[Key(dir, on: machine)]?.isRepo }

    static func branch(_ dir: URL, on machine: Machine) -> String? { cache[Key(dir, on: machine)]?.branch }

    static func churn(_ dir: URL, on machine: Machine) -> GitChurn? { cache[Key(dir, on: machine)]?.churn }

    static func repoRoot(_ dir: URL, on machine: Machine) -> URL? { cache[Key(dir, on: machine)]?.repoRoot }

    static func worktrees(_ dir: URL, on machine: Machine) -> WorktreeListing? { listings[Key(dir, on: machine)] }

    static func forgetWorktree(at path: URL, on machine: Machine) {
        let target = path.standardizedFileURL
        for (dir, listing) in listings where dir.machine == machine {
            listings[dir] = WorktreeListing(
                commonDir: listing.commonDir,
                worktrees: listing.worktrees.filter { $0.path.standardizedFileURL != target })
        }
        for dir in Set(listings.keys).union(listingProbes.keys) { listingProbes[dir, default: 0] += 1 }
    }

    // Git runs only when its answer can have changed: this Mac's HEAD file moved, or another machine's answer aged.
    static func refresh(_ dirs: [URL], on machine: Machine, completion: @escaping () -> Void) {
        let now = WindowController.clock.now
        for key in dirs.map({ Key($0, on: machine) }) {
            let known = cache[key]
            let head = machine == .thisMac ? known?.head : nil
            if head == nil, let probedAt = known?.probedAt,
                now.timeIntervalSince(probedAt) < WindowController.remoteBranchProbeInterval
            {
                DispatchQueue.main.async(execute: completion)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let before = head.flatMap(modificationDate)
                if let before, before == known?.headStamp { return DispatchQueue.main.async(execute: completion) }
                let facts = GitRepo.facts(at: key.folder, on: machine)
                let after = machine == .thisMac ? facts.flatMap { modificationDate(of: $0.head) } : nil
                DispatchQueue.main.async {
                    cache[key, default: Status()].isRepo = facts != nil
                    cache[key, default: Status()].repoRoot = facts?.root
                    cache[key, default: Status()].branch = facts?.branch
                    cache[key, default: Status()].head = machine == .thisMac ? facts?.head : nil
                    cache[key, default: Status()].headStamp = before == after || head != facts?.head ? after : nil
                    cache[key, default: Status()].probedAt = now
                    if facts == nil { cache[key, default: Status()].churn = nil }
                    completion()
                }
            }
        }
    }

    nonisolated private static func modificationDate(of file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    /// Bounded so a stalled mount cannot take the app's worker threads with it.
    private static let churnQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    @discardableResult
    static func refreshChurn(_ dirs: [URL], on machine: Machine, completion: @escaping () -> Void) -> RefreshToken {
        let token = RefreshToken()
        for key in dirs.map({ Key($0, on: machine) }) {
            let probe = BlockOperation {
                let churn = churnNow(for: key.folder, on: machine)
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    cache[key, default: Status()].churn = churn
                    completion()
                }
            }
            token.operations.append(probe)
            churnQueue.addOperation(probe)
        }
        return token
    }

    private static let worktreeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    @discardableResult
    static func refreshWorktrees(
        _ dirs: [URL], on machine: Machine, completion: @escaping (URL, WorktreeListing) -> Void
    ) -> RefreshToken {
        let token = RefreshToken()
        for key in dirs.map({ Key($0, on: machine) }) {
            listingProbes[key, default: 0] += 1
            let asked = listingProbes[key]
            let probe = BlockOperation {
                let commonDir = WorktreeStore.commonDir(of: key.folder, on: machine)
                let worktrees = (try? WorktreeStore.list(in: key.folder, on: machine, pruning: false)) ?? []
                DispatchQueue.main.async {
                    let listing = WorktreeListing(commonDir: commonDir, worktrees: worktrees)
                    if listingProbes[key] == asked { listings[key] = listing }
                    guard !token.isCancelled else { return }
                    completion(key.folder, listing)
                }
            }
            token.operations.append(probe)
            worktreeQueue.addOperation(probe)
        }
        return token
    }

    /// `--no-optional-locks` so a probe never takes the index lock from the user's own git.
    nonisolated private static func churnNow(for dir: URL, on machine: Machine) -> GitChurn? {
        guard GitRepo.repoRoot(for: dir, on: machine) != nil,
            case .success(let output) = GitCommand.run(
                ["--no-optional-locks", "status", "--porcelain=v2", "--branch"], in: dir, on: machine)
        else { return nil }
        return GitChurn.parse(output)
    }

    /// Serial so a hung mount holds one thread across every window, and never a churn probe's slot.
    private static let removedWorktreeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    static func removedWorktrees(among roots: [URL], on machine: Machine, completion: @escaping (Set<URL>) -> Void) {
        #if DEBUG
            if let isRemoved = WorktreeStore.isRemovedOverrideForTesting {
                completion(Set(roots.filter(isRemoved)))
                return
            }
        #endif
        removedWorktreeQueue.addOperation {
            let removed = Set(roots.filter { WorktreeStore.isRemoved(at: $0, on: machine) })
            DispatchQueue.main.async { completion(removed) }
        }
    }

    static func createOptions(
        in dir: URL, on machine: Machine, completion: @escaping (WorktreeStore.CreateOptions) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let options = WorktreeStore.createOptions(in: dir, on: machine)
            DispatchQueue.main.async { completion(options) }
        }
    }

    nonisolated static func repoRoot(for cwd: URL?, on machine: Machine, completion: @escaping (URL?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let root = GitRepo.repoRoot(for: cwd, on: machine)
            DispatchQueue.main.async { completion(root) }
        }
    }

    #if DEBUG
        static func setWorktreesForTesting(_ listing: WorktreeListing, for dir: URL, on machine: Machine = .thisMac) {
            listings[Key(dir, on: machine)] = listing
        }

        static func resetForTesting() {
            cache = [:]
            listings = [:]
            listingProbes = [:]
        }
    #endif
}
