import AppLog
import Foundation
import WorktreeKit
import os

enum GitRepoStatus {
    private struct Status {
        var isRepo: Bool?
        var isFailing = false
        var repoRoot: URL?
        var branch: String?
        var churn: GitChurn?
        var head: URL?
        var headStamp: Date?
        var probedAt: Date?
        var gitEntry: URL?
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
    // A walk a stalled mount holds stays here, so a folder never has two stuck at once.
    private static var gitEntryWalks: Set<Key> = []

    /// Per caller, because two windows' pickers share the queue and a global cancel drops the other's answers.
    final class RefreshToken {
        nonisolated let gate = Subprocess.LaunchGate()
        // Weak, because each probe's block holds its token: a strong list would keep both alive forever.
        fileprivate let operations = NSHashTable<Operation>.weakObjects()

        nonisolated var isCancelled: Bool { gate.isClosed }

        func cancel() {
            gate.close()
            for operation in operations.allObjects { operation.cancel() }
        }

        #if DEBUG
            var isSettledForTesting: Bool { operations.allObjects.allSatisfy(\.isFinished) }
        #endif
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

    // Git runs only when its answer can have changed: this Mac's HEAD file moved, a `.git` appeared above a folder outside
    // a repo, or the answer aged. A failure waits out the interval too, so a hung mount never queues a probe per poll.
    // `isRetry` is for a person who asked again, and waits for nothing.
    @discardableResult
    static func refresh(
        _ dirs: [URL], on machine: Machine, isRetry: Bool = false, completion: @escaping () -> Void
    ) -> RefreshToken {
        let token = RefreshToken()
        let now = WindowController.clock.now
        for key in dirs.map({ Key($0, on: machine) }) {
            let known = cache[key]
            let head = machine == .thisMac ? known?.head : nil
            let isFresh =
                !isRetry
                && known?.probedAt.map {
                    now.timeIntervalSince($0) < WindowController.remoteBranchProbeInterval
                } ?? false
            if isFresh, known?.isFailing == true || machine != .thisMac {
                DispatchQueue.main.async(execute: completion)
                continue
            }
            let walks = machine == .thisMac && known?.isRepo != true && !gitEntryWalks.contains(key)
            if isFresh, known?.isRepo == false, !walks {
                DispatchQueue.main.async(execute: completion)
                continue
            }
            if walks { gitEntryWalks.insert(key) }
            let walked: @Sendable () -> Void = { DispatchQueue.main.async { gitEntryWalks.remove(key) } }
            let walkStarted = OSAllocatedUnfairLock(initialState: false)
            let probe = BlockOperation {
                let before = head.flatMap(modificationDate)
                if let before, before == known?.headStamp {
                    return DispatchQueue.main.async { if !token.isCancelled { completion() } }
                }
                guard !token.isCancelled else { return }
                walkStarted.withLock { $0 = true }
                let walk = walks ? nearestGitEntry(at: key.folder, then: walked) : nil
                if isFresh, let walk, walk.entry == known?.gitEntry {
                    return DispatchQueue.main.async { if !token.isCancelled { completion() } }
                }
                let gitEntry = walk.map(\.entry) ?? known?.gitEntry
                guard !token.isCancelled else { return }
                let probe = GitRepo.probe(at: key.folder, on: machine, gate: token.gate)
                let facts = probe.facts
                let after = machine == .thisMac ? facts.flatMap { modificationDate(of: $0.head) } : nil
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    if case .failed(let error) = probe {
                        if cache[key]?.isFailing != true {
                            Log.warning(
                                "git could not read \(key.folder.path): \(error.localizedDescription)",
                                category: .workspace)
                        }
                        cache[key, default: Status()].isFailing = true
                        cache[key, default: Status()].probedAt = WindowController.clock.now
                        return completion()
                    }
                    cache[key, default: Status()].isFailing = false
                    cache[key, default: Status()].isRepo = facts != nil
                    cache[key, default: Status()].repoRoot = facts?.root
                    cache[key, default: Status()].branch = facts?.branch
                    cache[key, default: Status()].head = machine == .thisMac ? facts?.head : nil
                    cache[key, default: Status()].headStamp = before == after || head != facts?.head ? after : nil
                    cache[key, default: Status()].probedAt = now
                    cache[key, default: Status()].gitEntry = gitEntry
                    if facts == nil { cache[key, default: Status()].churn = nil }
                    completion()
                }
            }
            if walks { probe.completionBlock = { if !walkStarted.withLock({ $0 }) { walked() } } }
            token.operations.add(probe)
            submit(probe, to: branchQueue)
        }
        return token
    }

    private static let branchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    nonisolated private static let fileReadQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    nonisolated private static let fileReads = OSAllocatedUnfairLock(initialState: Set<URL>())

    private struct GitEntryWalk: Sendable {
        let entry: URL?
    }

    #if DEBUG
        nonisolated struct GitEntryWalkOverride: Sendable {
            var find: (@Sendable (URL) -> URL?)?
            var deadline: TimeInterval?
        }

        nonisolated static let gitEntryWalkOverrideForTesting = OSAllocatedUnfairLock(
            initialState: GitEntryWalkOverride())
    #endif

    nonisolated private static func nearestGitEntry(at folder: URL, then walked: @escaping @Sendable () -> Void)
        -> GitEntryWalk?
    {
        var deadline: TimeInterval = 1
        var find: @Sendable (URL) -> URL? = { nearestGitEntry(at: $0.resolvingSymlinksInPath()) }
        #if DEBUG
            let override = gitEntryWalkOverrideForTesting.withLock { $0 }
            deadline = override.deadline ?? deadline
            find = override.find ?? find
        #endif
        let readEntry = find
        return readFileSystem(at: folder, deadline: deadline, then: walked) {
            GitEntryWalk(entry: readEntry(folder))
        }
    }

    // A file too, since a worktree's `.git` is one.
    nonisolated private static func nearestGitEntry(at folder: URL) -> URL? {
        var dir = folder.standardizedFileURL.path as NSString
        while true {
            let entry = dir.appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: entry) { return URL(fileURLWithPath: entry) }
            let parent = dir.deletingLastPathComponent as NSString
            guard parent != dir else { return nil }
            dir = parent
        }
    }

    nonisolated private static func modificationDate(of file: URL) -> Date? {
        readFileSystem(at: file) {
            (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        } ?? nil
    }

    nonisolated private static func readFileSystem<Value: Sendable>(
        at path: URL, deadline: TimeInterval = 1, then complete: @escaping @Sendable () -> Void = {},
        read: @escaping @Sendable () -> Value
    ) -> Value? {
        let admitted = fileReads.withLock { paths in
            paths.count < fileReadQueue.maxConcurrentOperationCount && paths.insert(path).inserted
        }
        guard admitted else {
            complete()
            return nil
        }
        let result = OSAllocatedUnfairLock<Value?>(initialState: nil)
        // swiftlint:disable:next dispatch_semaphore - it runs on branchQueue, an OperationQueue, never the cooperative pool.
        let done = DispatchSemaphore(value: 0)
        fileReadQueue.addOperation {
            let value = read()
            result.withLock { $0 = value }
            _ = fileReads.withLock { $0.remove(path) }
            done.signal()
            complete()
        }
        guard done.wait(timeout: .now() + deadline) == .success else { return nil }
        return result.withLock { $0 }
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
                let churn = churnNow(for: key.folder, on: machine, unless: token)
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    if case .success(let churn) = churn { cache[key, default: Status()].churn = churn }
                    completion()
                }
            }
            token.operations.add(probe)
            submit(probe, to: churnQueue)
        }
        return token
    }

    private static let worktreeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    // A Mac with no git answers with what is known, because nothing there is for the user to retry.
    @discardableResult
    static func refreshWorktrees(
        _ dirs: [URL], on machine: Machine, completion: @escaping (URL, Result<WorktreeListing, Error>) -> Void
    ) -> RefreshToken {
        let token = RefreshToken()
        for key in dirs.map({ Key($0, on: machine) }) {
            listingProbes[key, default: 0] += 1
            let asked = listingProbes[key]
            let probe = BlockOperation {
                let commonDir = WorktreeStore.commonDir(of: key.folder, on: machine, gate: token.gate)
                guard !token.isCancelled else { return }
                let worktrees = Result {
                    try WorktreeStore.list(in: key.folder, on: machine, pruning: false, gate: token.gate)
                }
                let listed: [Worktree]
                switch worktrees {
                case .success(let worktrees): listed = worktrees
                case .failure(WorktreeStore.WorktreeError.notARepo): listed = []
                case .failure(let error):
                    guard !(error is Subprocess.Cancelled) else { return }
                    let hasGit = machine != .thisMac || GitCommand.isAvailable
                    return DispatchQueue.main.async {
                        guard !token.isCancelled else { return }
                        guard hasGit else {
                            let known = listings[key] ?? WorktreeListing(commonDir: nil, worktrees: [])
                            return completion(key.folder, .success(known))
                        }
                        Log.warning(
                            "git could not list the worktrees of \(key.folder.path): \(error.localizedDescription)",
                            category: .workspace)
                        completion(key.folder, .failure(error))
                    }
                }
                let listing = WorktreeListing(commonDir: commonDir, worktrees: listed)
                DispatchQueue.main.async {
                    if listingProbes[key] == asked { listings[key] = listing }
                    guard !token.isCancelled else { return }
                    completion(key.folder, .success(listing))
                }
            }
            token.operations.add(probe)
            submit(probe, to: worktreeQueue)
        }
        return token
    }

    // `--no-optional-locks` so a probe never takes the index lock from the user's own git. A failure keeps the last churn.
    nonisolated private static func churnNow(for dir: URL, on machine: Machine, unless token: RefreshToken)
        -> Result<GitChurn?, Error>
    {
        guard !token.isCancelled else { return .success(nil) }
        switch GitRepo.probe(at: dir, on: machine, gate: token.gate) {
        case .notARepo: return .success(nil)
        case .failed(let error): return .failure(error)
        case .repo: break
        }
        guard !token.isCancelled else { return .success(nil) }
        return GitCommand.run(
            ["--no-optional-locks", "status", "--porcelain=v2", "--branch"], in: dir, on: machine, gate: token.gate
        ).map { GitChurn.parse($0) }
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
        submit(
            BlockOperation {
                let removed = Set(roots.filter { WorktreeStore.isRemoved(at: $0, on: machine) })
                DispatchQueue.main.async { completion(removed) }
            }, to: removedWorktreeQueue)
    }

    private static let repoProbeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private static let worktreeOptionsQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func createOptions(
        in dir: URL, on machine: Machine, completion: @escaping (WorktreeStore.CreateOptions) -> Void
    ) -> RefreshToken {
        read(
            { WorktreeStore.createOptions(in: dir, on: machine, gate: $0) }, on: worktreeOptionsQueue, then: completion)
    }

    static func probe(_ cwd: URL?, on machine: Machine, completion: @escaping (GitRepo.Probe) -> Void) -> RefreshToken {
        read(
            { gate in cwd.map { GitRepo.probe(at: $0, on: machine, gate: gate) } ?? .notARepo },
            on: repoProbeQueue, then: completion)
    }

    private static func read<Answer>(
        _ work: @escaping (Subprocess.LaunchGate) -> Answer, on queue: OperationQueue,
        then completion: @escaping (Answer) -> Void
    ) -> RefreshToken {
        let token = RefreshToken()
        let read = BlockOperation {
            let answer = work(token.gate)
            DispatchQueue.main.async { if !token.isCancelled { completion(answer) } }
        }
        token.operations.add(read)
        submit(read, to: queue)
        return token
    }

    private static func submit(_ operation: Operation, to queue: OperationQueue) {
        #if DEBUG
            probeSequence += 1
        #endif
        queue.addOperation(operation)
    }

    #if DEBUG
        private static var probeSequence = 0

        static func settleProbesForTesting() async {
            let queues = [
                branchQueue, churnQueue, worktreeQueue, removedWorktreeQueue, repoProbeQueue, worktreeOptionsQueue,
            ]
            var drained: Int
            repeat {
                drained = probeSequence
                for queue in queues {
                    await withCheckedContinuation { done in queue.addBarrierBlock { done.resume() } }
                }
                await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            } while drained != probeSequence
        }

        static func setWorktreesForTesting(_ listing: WorktreeListing, for dir: URL, on machine: Machine = .thisMac) {
            listings[Key(dir, on: machine)] = listing
        }

        static func suspendProbesForTesting(_ isSuspended: Bool) { branchQueue.isSuspended = isSuspended }

        static func walksGitEntryForTesting(_ dir: URL) -> Bool { gitEntryWalks.contains(Key(dir, on: .thisMac)) }

        static func resetForTesting() {
            cache = [:]
            listings = [:]
            listingProbes = [:]
            gitEntryWalks = []
        }
    #endif
}
