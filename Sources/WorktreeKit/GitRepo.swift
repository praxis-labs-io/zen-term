import Foundation

public nonisolated enum GitRepo {
    public struct Facts: Equatable, Sendable {
        public let root: URL
        public let branch: String?
        // The file whose change can change this answer: a checkout rewrites it, a commit on a branch does not.
        public let head: URL

        public init(root: URL, branch: String?, head: URL) {
            self.root = root
            self.branch = branch
            self.head = head
        }
    }

    private struct Location {
        let gitDir: String
        let cdup: String
        let toplevel: String
    }

    private static let located = ["rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel"]

    public enum Probe: Sendable {
        case repo(Facts)
        case notARepo
        // Git could not answer, such as a timeout or a machine out of reach, so the folder may still be a repo.
        case failed(Error)

        public var facts: Facts? {
            guard case .repo(let facts) = self else { return nil }
            return facts
        }
    }

    // `-C`, so git answers a folder that is gone on any machine; a run started in it fails before git does.
    // An unborn HEAD fails the call after printing where the repo is, so only it asks again.
    public static func probe(at dir: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) -> Probe {
        let dir = dir.standardizedFileURL
        let asked = ["-C", dir.path] + located + ["HEAD", "--abbrev-ref", "HEAD"]
        let output: Subprocess.Output
        switch GitCommand.output(asked, in: nil, on: machine, gate: gate) {
        case .success(let answered): output = answered
        case .failure(let error): return .failed(error)
        }
        guard output.stdout.hasPrefix("/") else {
            guard isOutsideARepo(output.stderr) else {
                return .failed(GitCommand.Failure(status: output.status, stderr: output.stderr))
            }
            return .notARepo
        }
        let location: Location
        let branch: String?
        if output.status == 0 {
            var lines = output.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let ref = lines.popLast(), let sha = lines.popLast(), let found = locate(lines) else {
                return .notARepo
            }
            location = found
            branch = ref == "HEAD" ? String(sha.prefix(7)) : ref
        } else {
            let output: String
            switch GitCommand.run(located, in: dir, on: machine, gate: gate) {
            case .success(let answered): output = answered
            case .failure(let error): return .failed(error)
            }
            guard let found = locate(output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            else { return .notARepo }
            location = found
            let unborn = try? GitCommand.run(
                ["symbolic-ref", "--short", "-q", "HEAD"], in: dir, on: machine, gate: gate
            ).get()
            branch = unborn.flatMap { $0.isEmpty ? nil : $0 }
        }
        let root = root(of: dir, toplevel: location.toplevel, cdup: location.cdup, on: machine)
        if root.path != dir.path, root.path == MachineCommand.home(of: machine)?.standardizedFileURL.path {
            return .notARepo
        }
        let head = URL(fileURLWithPath: location.gitDir, isDirectory: true).appendingPathComponent("HEAD")
        return .repo(Facts(root: root, branch: branch, head: head))
    }

    // Only these prove a negative: git also refuses a checkout it will not trust, or a folder it may not enter.
    private static func isOutsideARepo(_ stderr: String) -> Bool {
        stderr.contains("not a git repository")
            || (stderr.contains("cannot change to") && stderr.contains("No such file or directory"))
    }

    // Both paths may hold a newline, so the `../` steps between them, never a path line, mark where they split.
    private static func locate(_ lines: [String]) -> Location? {
        guard let cut = lines.indices.dropFirst().first(where: { lines[$0].allSatisfy { $0 == "." || $0 == "/" } }),
            cut + 1 < lines.count
        else { return nil }
        return Location(
            gitDir: lines[..<cut].joined(separator: "\n"), cdup: lines[cut],
            toplevel: lines[(cut + 1)...].joined(separator: "\n"))
    }

    // Git prints the resolved root, so `--show-cdup` keeps dir's own spelling unless a symlink inside the repo moved it.
    private static func root(of dir: URL, toplevel: String, cdup: String, on machine: Machine) -> URL {
        let resolved = URL(fileURLWithPath: toplevel, isDirectory: true).standardizedFileURL
        let spelled = cdup.isEmpty ? dir : dir.appendingPathComponent(cdup, isDirectory: true).standardizedFileURL
        let isSame =
            machine == .thisMac
            ? spelled.resolvingSymlinksInPath().path == resolved.resolvingSymlinksInPath().path
            : spelled.path == resolved.path
        return isSame ? spelled : resolved
    }

    // Nil when git could not answer too, for a caller that treats an unknown folder as no repo.
    public static func repoRoot(for cwd: URL?, on machine: Machine) -> URL? {
        cwd.flatMap { probe(at: $0, on: machine).facts?.root }
    }

    public static func currentBranch(_ dir: URL, on machine: Machine, gate: Subprocess.LaunchGate? = nil) -> String? {
        probe(at: dir, on: machine, gate: gate).facts?.branch
    }

    /// Where `path` sits inside `checkout`: the same spot under `repoRoot`, or `checkout` for the root itself.
    /// Nil when `path` is below `repoRoot` and that folder is not in `checkout`.
    public static func mirrored(_ path: URL, from repoRoot: URL?, into checkout: URL) -> URL? {
        let mirrored = mirrorPath(path, from: repoRoot, into: checkout)
        guard mirrored.path != checkout.standardizedFileURL.path else { return mirrored }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mirrored.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        return mirrored
    }

    public static func isInside(_ path: URL?, _ root: URL) -> Bool {
        guard let path = path?.standardizedFileURL.path else { return false }
        let target = root.standardizedFileURL.path
        return path == target || path.hasPrefix(target.hasSuffix("/") ? target : target + "/")
    }

    public static func mirrorPath(_ path: URL, from repoRoot: URL?, into checkout: URL) -> URL {
        let checkout = checkout.standardizedFileURL
        guard let base = repoRoot?.standardizedFileURL.path else { return checkout }
        let inside = path.standardizedFileURL.path
        guard inside.hasPrefix(base + "/") else { return checkout }
        return checkout.appendingPathComponent(String(inside.dropFirst(base.count + 1))).standardizedFileURL
    }
}
