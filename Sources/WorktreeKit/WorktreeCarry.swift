import Foundation

// Nothing throws: a missing entry is normal and must never stop a worktree being made.
public struct CarryReport: Equatable, Sendable {

    public init(carried: [String], skipped: [Skipped]) {
        self.carried = carried
        self.skipped = skipped
    }
    public struct Skipped: Equatable, Sendable {

        public init(name: String, reason: Reason) {
            self.name = name
            self.reason = reason
        }
        public enum Reason: Equatable, Sendable {
            case leavesTheWorkspace
            case notThere
            // Carrying it would leave git reporting a modification forever.
            case tracked
            case unreadable
            case alreadyInTheWorktree
            case workspaceNotInTheWorktree
            case copyFailed(String)
        }

        public let name: String
        public let reason: Reason
    }

    public let carried: [String]
    public let skipped: [Skipped]

    public var isEmpty: Bool { carried.isEmpty && skipped.isEmpty }

    // `.notThere` is left out: one entry covers a repo before and after its first install.
    public var lost: [Skipped] { skipped.filter { $0.reason != .notThere } }
}

extension CarryReport.Skipped.Reason {
    public var explanation: String {
        switch self {
        case .leavesTheWorkspace: return "points outside the workspace"
        case .notThere: return "isn't there"
        case .tracked: return "is tracked by git"
        case .unreadable: return "couldn't be checked with git"
        case .alreadyInTheWorktree: return "was already in the worktree"
        case .workspaceNotInTheWorktree: return "needs a folder this worktree doesn't have"
        case .copyFailed(let reason): return "didn't copy: \(reason)"
        }
    }
}

public nonisolated struct IgnoredCatalog: Equatable, Sendable {
    public let entries: [String]
    public let resting: [String]
    public let fileCounts: [String: Int]

    public init(entries: [String], resting: [String], fileCounts: [String: Int]) {
        self.entries = entries
        self.resting = resting
        self.fileCounts = fileCounts
    }
}

// Blocking, and it can move gigabytes: never call it on main.
public nonisolated enum WorktreeCarry {
    /// Copies into `workspace`'s own folder inside `checkout`, skipping every entry when the checkout lacks that folder.
    public static func copy(
        _ entries: [String], from workspace: URL, intoCheckout checkout: URL, repoRoot: URL?, on machine: Machine,
        onEntry: ((String) -> Void)? = nil
    ) -> CarryReport {
        guard let destination = GitRepo.mirrored(workspace, from: repoRoot, into: checkout) else {
            return CarryReport(
                carried: [],
                skipped: entries.map { CarryReport.Skipped(name: $0, reason: .workspaceNotInTheWorktree) })
        }
        return copy(entries, from: workspace, into: destination, on: machine, onEntry: onEntry)
    }

    public static func copy(
        _ entries: [String], from source: URL, into worktree: URL, on machine: Machine,
        onEntry: ((String) -> Void)? = nil
    ) -> CarryReport {
        let plans = entries.map { plan($0, from: source, into: worktree, on: machine) }
        let paths = [source, worktree] + plans.flatMap(\.paths)
        let check: Check
        switch CarryScript.facts(of: paths, on: machine) {
        case .failure(let failed):
            for entry in entries { onEntry?(entry) }
            return CarryReport(
                carried: [], skipped: entries.map { CarryReport.Skipped(name: $0, reason: .copyFailed(failed.reason)) })
        case .success(let found):
            check = Check(
                facts: Dictionary(zip(paths, found), uniquingKeysWith: { first, _ in first }),
                sourceRoot: found[0].resolved, worktreeRoot: found[1].resolved)
        }

        var carried: [String] = []
        var skipped: [CarryReport.Skipped] = []
        var written: [String] = []
        for plan in plans {
            onEntry?(plan.name)
            let outcome = carry(plan, checking: check, besides: written, on: machine)
            if let reason = outcome.skipped {
                skipped.append(CarryReport.Skipped(name: plan.name, reason: reason))
            } else {
                carried.append(plan.name)
                written.append(contentsOf: outcome.wrote)
            }
        }
        return CarryReport(carried: carried, skipped: skipped)
    }

    // A check that could not run lists every entry: the removal confirm may overstate what it deletes, never hide it.
    public static func carried(_ entries: [String], in worktree: URL, on machine: Machine) -> [String] {
        let present = entries.compactMap { entry in containedPath(entry, under: worktree).map { (entry, $0) } }
        guard case .success(let facts) = CarryScript.facts(of: present.map(\.1), on: machine) else {
            return present.map(\.0)
        }
        return zip(present, facts).compactMap { entry, facts in
            switch facts.kind {
            case .directory: return entry.0 + "/"
            case .file: return entry.0
            case .missing, .danglingLink: return nil
            }
        }
    }

    private struct Plan {
        enum Git {
            case untracked
            case tracked(Ignored)
            case unreadable
        }

        // What git ignores inside a tracked folder, the only part of it a carry may bring.
        enum Ignored {
            case files([Pair])
            case leavesTheWorkspace
            case unreadable
        }

        struct Pair {
            let from: URL
            let to: URL
        }

        let name: String
        let pair: Pair?
        let git: Git

        var paths: [URL] {
            guard let pair else { return [] }
            guard case .tracked(.files(let ignored)) = git else { return [pair.from, pair.to] }
            return [pair.from, pair.to] + ignored.flatMap { [$0.from, $0.to] }
        }
    }

    private struct Check {
        let facts: [URL: CarryScript.Facts]
        let sourceRoot: String
        let worktreeRoot: String

        func reads(_ pair: Plan.Pair) -> Bool {
            guard let from = facts[pair.from]?.resolved, let to = facts[pair.to]?.resolved else { return false }
            return from.hasPrefix(sourceRoot + "/") && (to == worktreeRoot || to.hasPrefix(worktreeRoot + "/"))
        }
    }

    // A tracked folder's ignored files are listed up front, so one script run reads every path before anything copies.
    private static func plan(_ name: String, from source: URL, into worktree: URL, on machine: Machine) -> Plan {
        guard let from = containedPath(name, under: source), let to = containedPath(name, under: worktree) else {
            return Plan(name: name, pair: nil, git: .unreadable)
        }
        let git: Plan.Git
        switch isTracked(name, in: source, on: machine) {
        case .none: git = .unreadable
        case .some(false): git = .untracked
        case .some(true): git = .tracked(ignored(under: name, from: source, into: worktree, on: machine))
        }
        return Plan(name: name, pair: Plan.Pair(from: from, to: to), git: git)
    }

    private static func ignored(under name: String, from source: URL, into worktree: URL, on machine: Machine)
        -> Plan.Ignored
    {
        guard let inside = ignoredPaths(in: source, under: name, on: machine) else { return .unreadable }
        var pairs: [Plan.Pair] = []
        for entry in inside {
            guard let from = containedPath(entry.path, under: source),
                let to = containedPath(entry.path, under: worktree)
            else { return .leavesTheWorkspace }
            pairs.append(Plan.Pair(from: from, to: to))
        }
        return .files(pairs)
    }

    private static func carry(_ plan: Plan, checking check: Check, besides written: [String], on machine: Machine)
        -> (skipped: CarryReport.Skipped.Reason?, wrote: [String])
    {
        guard let pair = plan.pair, let from = check.facts[pair.from], let to = check.facts[pair.to] else {
            return (.leavesTheWorkspace, [])
        }
        guard from.exists else { return (.notThere, []) }
        guard check.reads(pair) else { return (.leavesTheWorkspace, []) }
        switch plan.git {
        case .unreadable:
            return (.unreadable, [])
        case .tracked(let ignored):
            guard from.kind == .directory else { return (.tracked, []) }
            switch ignored {
            case .unreadable: return (.unreadable, [])
            case .leavesTheWorkspace: return (.leavesTheWorkspace, [])
            case .files(let pairs):
                guard !pairs.isEmpty else { return (.notThere, []) }
                guard pairs.allSatisfy(check.reads) else { return (.leavesTheWorkspace, []) }
                let fresh = pairs.filter { check.facts[$0.to]?.isEntry == false }
                guard !fresh.isEmpty else { return (nil, []) }
                switch CarryScript.copy(fresh.map { ($0.from, $0.to) }, on: machine) {
                case .failure(let failed): return (.copyFailed(failed.reason), [])
                case .success(let found): return (nil, fresh.map(\.to.path).filter { !found.contains($0) })
                }
            }
        case .untracked:
            break
        }
        guard !to.isEntry, !overlaps(pair.to.path, written) else { return (.alreadyInTheWorktree, []) }
        switch CarryScript.copy([(pair.from, pair.to)], on: machine) {
        case .failure(let failed): return (.copyFailed(failed.reason), [])
        case .success(let found) where found.contains(pair.to.path): return (.alreadyInTheWorktree, [])
        case .success: return (nil, [pair.to.path])
        }
    }

    // The facts were read before the first copy, so an earlier entry of this carry may have written this path since.
    private static func overlaps(_ path: String, _ written: [String]) -> Bool {
        written.contains { $0 == path || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
    }

    public static func ignoredEntries(in workspace: URL, chosen: Set<String>) -> IgnoredCatalog? {
        guard let reported = ignoredPaths(in: workspace, under: nil, on: .thisMac) else { return nil }
        return fold(reported, chosen: chosen)
    }

    // Git collapses a folder only when it tracks nothing inside, so a tracked `.keep` sprays every file.
    private static func fold(_ reported: [(path: String, isDirectory: Bool)], chosen: Set<String>)
        -> IgnoredCatalog
    {
        let chosenParents = Set(chosen.map { ($0 as NSString).deletingLastPathComponent })
        var files: [String: [String]] = [:]
        for entry in reported where !entry.isDirectory {
            let parent = (entry.path as NSString).deletingLastPathComponent
            guard !parent.isEmpty else { continue }
            files[parent, default: []].append(entry.path)
        }
        let directories = Set(reported.filter(\.isDirectory).map(\.path))
        let folded = files.filter { parent, kids in
            kids.count > 1 && !chosenParents.contains(parent)
                && !directories.contains { ($0 as NSString).deletingLastPathComponent == parent }
        }
        var entries: [String] = []
        var resting: [String] = []
        var seen: Set<String> = []
        for entry in reported {
            let parent = (entry.path as NSString).deletingLastPathComponent
            guard !entry.isDirectory, let siblings = folded[parent] else {
                entries.append(entry.path)
                resting.append(entry.path)
                continue
            }
            if seen.insert(parent).inserted {
                entries.append(parent)
                resting.append(parent)
                entries.append(contentsOf: siblings)
            }
        }
        return IgnoredCatalog(
            entries: entries, resting: resting, fileCounts: folded.mapValues(\.count))
    }

    // Porcelain paths are relative to the repo root, not the directory git ran in.
    private static func ignoredPaths(in workspace: URL, under path: String?, on machine: Machine)
        -> [(path: String, isDirectory: Bool)]?
    {
        guard let prefix = repoPrefix(of: workspace, on: machine) else { return nil }
        var args = ["--literal-pathspecs", "status", "--porcelain", "--ignored", "-z"]
        if let path { args += ["--", prefix + path] }
        guard case .success(let output) = GitCommand.run(args, in: workspace, on: machine) else { return nil }
        return output.split(separator: "\0").compactMap { line in
            guard line.hasPrefix("!! ") else { return nil }
            var entry = line.dropFirst(3)
            if entry.hasSuffix("/") { entry = entry.dropLast() }
            guard entry.hasPrefix(prefix) else { return nil }
            let relative = String(entry.dropFirst(prefix.count))
            guard !relative.isEmpty else { return nil }
            return (relative, line.hasSuffix("/"))
        }
    }

    private static func repoPrefix(of workspace: URL, on machine: Machine) -> String? {
        guard case .success(let output) = GitCommand.run(["rev-parse", "--show-prefix"], in: workspace, on: machine)
        else { return nil }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // `--` ends option parsing but not pathspec globbing, hence `--literal-pathspecs`.
    private static func isTracked(_ name: String, in repo: URL, on machine: Machine) -> Bool? {
        let args = ["--literal-pathspecs", "ls-files", "-z", "--", name]
        switch GitCommand.run(args, in: repo, on: machine) {
        case .success(let output): return !output.isEmpty
        case .failure: return nil
        }
    }

    private static func containedPath(_ name: String, under root: URL) -> URL? {
        let base = root.standardizedFileURL
        let target = base.appendingPathComponent(name).standardizedFileURL
        guard target != base, target.path.hasPrefix(base.path + "/") else { return nil }
        return target
    }
}
