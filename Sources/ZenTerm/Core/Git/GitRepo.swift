import Foundation

nonisolated enum GitRepo {
    struct Facts: Equatable {
        let root: URL
        let branch: String?
    }

    // `--show-cdup` keeps dir's spelling, an unborn HEAD fails the first call, and `~` dotfiles never enclose.
    static func facts(at dir: URL, on machine: Machine) -> Facts? {
        let dir = dir.standardizedFileURL
        let cdup: String
        let branch: String?
        switch GitCommand.run(["rev-parse", "--show-cdup", "HEAD", "--abbrev-ref", "HEAD"], in: dir, on: machine) {
        case .success(let output):
            let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count == 2 || lines.count == 3, let ref = lines.last else { return nil }
            cdup = lines.count == 3 ? lines[0] : ""
            branch = ref == "HEAD" ? String(lines[lines.count - 2].prefix(7)) : ref
        case .failure:
            guard case .success(let output) = GitCommand.run(["rev-parse", "--show-cdup"], in: dir, on: machine)
            else { return nil }
            cdup = output
            let unborn = try? GitCommand.run(["symbolic-ref", "--short", "-q", "HEAD"], in: dir, on: machine).get()
            branch = unborn.flatMap { $0.isEmpty ? nil : $0 }
        }
        let root = cdup.isEmpty ? dir : dir.appendingPathComponent(cdup, isDirectory: true).standardizedFileURL
        if root.path != dir.path, root.path == MachineCommand.home(of: machine)?.standardizedFileURL.path {
            return nil
        }
        return Facts(root: root, branch: branch)
    }

    static func repoRoot(for cwd: URL?, on machine: Machine) -> URL? {
        cwd.flatMap { facts(at: $0, on: machine)?.root }
    }

    static func currentBranch(_ dir: URL, on machine: Machine) -> String? {
        facts(at: dir, on: machine)?.branch
    }

    /// Where `path` sits inside `checkout`: the same spot under `repoRoot`, or `checkout` for the root itself.
    /// Nil when `path` is below `repoRoot` and that folder is not in `checkout`.
    static func mirrored(_ path: URL, from repoRoot: URL?, into checkout: URL) -> URL? {
        let mirrored = mirrorPath(path, from: repoRoot, into: checkout)
        guard mirrored.path != checkout.standardizedFileURL.path else { return mirrored }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mirrored.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        return mirrored
    }

    static func isInside(_ path: URL?, _ root: URL) -> Bool {
        guard let path = path?.standardizedFileURL.path else { return false }
        let target = root.standardizedFileURL.path
        return path == target || path.hasPrefix(target.hasSuffix("/") ? target : target + "/")
    }

    static func mirrorPath(_ path: URL, from repoRoot: URL?, into checkout: URL) -> URL {
        let checkout = checkout.standardizedFileURL
        guard let base = repoRoot?.standardizedFileURL.path else { return checkout }
        let inside = path.standardizedFileURL.path
        guard inside.hasPrefix(base + "/") else { return checkout }
        return checkout.appendingPathComponent(String(inside.dropFirst(base.count + 1))).standardizedFileURL
    }
}
