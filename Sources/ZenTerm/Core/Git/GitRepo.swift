import Foundation

nonisolated enum GitRepo {
    struct Facts: Equatable {
        let root: URL
        let branch: String?
    }

    // An unborn HEAD fails the call after printing the root, so only it asks again; `~` dotfiles never enclose.
    static func facts(at dir: URL, on machine: Machine) -> Facts? {
        let dir = dir.standardizedFileURL
        let asked = ["rev-parse", "--show-toplevel", "--show-cdup", "HEAD", "--abbrev-ref", "HEAD"]
        guard case .success(let output) = GitCommand.output(asked, in: dir, on: machine) else { return nil }
        let lines = output.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let toplevel = lines.first, toplevel.hasPrefix("/") else { return nil }
        let branch: String?
        if output.status == 0, lines.count == 4 {
            branch = lines[3] == "HEAD" ? String(lines[2].prefix(7)) : lines[3]
        } else {
            let unborn = try? GitCommand.run(["symbolic-ref", "--short", "-q", "HEAD"], in: dir, on: machine).get()
            branch = unborn.flatMap { $0.isEmpty ? nil : $0 }
        }
        let root = root(of: dir, toplevel: toplevel, cdup: lines.count > 1 ? lines[1] : "", on: machine)
        if root.path != dir.path, root.path == MachineCommand.home(of: machine)?.standardizedFileURL.path {
            return nil
        }
        return Facts(root: root, branch: branch)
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
