#if DEBUG
    import Foundation

    @testable import WorktreeKit

    package enum GitFixture {
        private struct Templates {
            let plain: URL
            let withOrigin: URL
        }

        private static let builtTemplates: Result<Templates, Error> = {
            let root = templateRoot
            atexit { try? FileManager.default.removeItem(at: GitFixture.templateRoot) }
            let savedBound = GitCommand.Bound.secondsOverrideForTesting
            GitCommand.Bound.secondsOverrideForTesting = nil
            defer { GitCommand.Bound.secondsOverrideForTesting = savedBound }
            return Result {
                let plain = root.appendingPathComponent("plain", isDirectory: true)
                try buildRepo(at: plain)
                let withOrigin = root.appendingPathComponent("with-origin", isDirectory: true)
                let work = withOrigin.appendingPathComponent("work", isDirectory: true)
                let origin = withOrigin.appendingPathComponent("origin.git", isDirectory: true)
                try buildRepo(at: work)
                try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
                try run(["init", "--bare", "--initial-branch=main"], in: origin)
                try run(["remote", "add", "origin", origin.path], in: work)
                try run(["push", "-u", "origin", "main"], in: work)
                return Templates(plain: plain, withOrigin: withOrigin)
            }
        }()

        private static let templateRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen-git-fixture-\(UUID().uuidString)", isDirectory: true)

        private static func templates() throws -> Templates { try builtTemplates.get() }

        private static func buildRepo(at work: URL) throws {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try run(["init", "--initial-branch=main"], in: work)
            try run(["config", "user.email", "test@example.com"], in: work)
            try run(["config", "user.name", "Test"], in: work)
            try write("one\n", to: work.appendingPathComponent("tracked.txt"))
            try write(".build/\n.env\n", to: work.appendingPathComponent(".gitignore"))
            try run(["add", "."], in: work)
            try run(["commit", "-m", "first"], in: work)
        }

        private static func copyContents(of template: URL, into dir: URL) throws {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            for item in try fileManager.contentsOfDirectory(at: template, includingPropertiesForKeys: nil) {
                try fileManager.copyItem(at: item, to: dir.appendingPathComponent(item.lastPathComponent))
            }
        }

        @discardableResult
        package static func makeRepoWithOrigin(under root: URL) throws -> URL {
            try copyContents(of: templates().withOrigin, into: root)
            let work = root.appendingPathComponent("work", isDirectory: true)
            let origin = root.appendingPathComponent("origin.git", isDirectory: true)
            try run(["remote", "set-url", "origin", origin.path], in: work)
            return work
        }

        @discardableResult
        package static func makeRepo(at work: URL) throws -> URL {
            try copyContents(of: templates().plain, into: work)
            return work
        }

        @discardableResult
        package static func makeEmptyRepo(at dir: URL) throws -> URL {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try run(["init", "--initial-branch=main"], in: dir)
            return dir
        }

        package static func makeGitHang(in repo: URL) throws {
            let hooks = repo.appendingPathComponent(".git/hooks", isDirectory: true)
            try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
            let hang = hooks.appendingPathComponent("post-checkout")
            try write("#!/bin/sh\nexec /bin/sleep 30\n", to: hang)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hang.path)
            try run(["config", "core.fsmonitor", hang.path], in: repo)
        }

        // Fixture setup is real git even under a test's stand-in runner, so it goes around MachineCommand.
        @discardableResult
        package static func run(_ args: [String], in dir: URL) throws -> String {
            let output = try Subprocess.run(URL(fileURLWithPath: "/usr/bin/env"), ["git"] + args, in: dir, timeout: 30)
                .get()
            guard output.status == 0 else { throw GitCommand.Failure(status: output.status, stderr: output.stderr) }
            return output.stdout
        }

        package static func write(_ contents: String, to url: URL) throws {
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }

        package static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

        package static func branches(in repo: URL) throws -> [String] {
            let output = try run(["for-each-ref", "--format=%(refname:short)", "refs/heads"], in: repo)
            return output.split(separator: "\n").map(String.init).sorted()
        }
    }
#endif
