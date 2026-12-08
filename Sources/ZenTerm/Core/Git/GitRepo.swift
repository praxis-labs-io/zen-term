import Foundation

nonisolated enum GitRepo {
    struct Facts: Equatable {
        let root: URL
        let branch: String?
    }

    // A root may hold a newline, so fields read from the end; an unborn HEAD fails, so only it asks again.
    static func facts(at dir: URL, on machine: Machine) -> Facts? {
        let dir = dir.standardizedFileURL
        let asked = ["rev-parse", "--show-toplevel", "--show-cdup", "HEAD", "--abbrev-ref", "HEAD"]
        guard case .success(let output) = GitCommand.output(asked, in: dir, on: machine),
            output.stdout.hasPrefix("/")
        else { return nil }
        let located: (toplevel: String, cdup: String)
        let branch: String?
        if output.status == 0 {
            var lines = output.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count >= 4, let ref = lines.popLast(), let sha = lines.popLast(), let cdup = lines.popLast()
            else { return nil }
            located = (lines.joined(separator: "\n"), cdup)
            branch = ref == "HEAD" ? String(sha.prefix(7)) : ref
        } else {
            guard
                case .success(let root) = GitCommand.run(
                    ["rev-parse", "--show-toplevel", "--show-cdup"], in: dir, on: machine)
            else { return nil }
            located = splitCdup(root)
            let unborn = try? GitCommand.run(["symbolic-ref", "--short", "-q", "HEAD"], in: dir, on: machine).get()
            branch = unborn.flatMap { $0.isEmpty ? nil : $0 }
        }
        let root = root(of: dir, toplevel: located.toplevel, cdup: located.cdup, on: machine)
        if root.path != dir.path, root.path == MachineCommand.home(of: machine)?.standardizedFileURL.path {
            return nil
        }
        return Facts(root: root, branch: branch)
    }

    // Trimmed output drops an empty cdup, and a root never reads as `../` steps.
    private static func splitCdup(_ output: String) -> (toplevel: String, cdup: String) {
        guard let cut = output.lastIndex(of: "\n") else { return (output, "") }
        let last = String(output[output.index(after: cut)...])
        guard last.allSatisfy({ $0 == "." || $0 == "/" }) else { return (output, "") }
        return (String(output[..<cut]), last)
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
