import Foundation
import ServerTestSupport
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"))
@MainActor
final class LaunchSweepTests {
    private let root: TestServerRoot
    private var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(root.endpoint.environment) { $1 }
    }

    init() throws {
        root = try TestServerRoot()
    }

    @Test func aWorktreeRemovedByGitAfterItsBuildQuit_hasItsSessionStoppedAtTheNextLaunch() async throws {
        defer { root.end() }
        let repo = root.scratch.appendingPathComponent("repo")
        let worktree = root.scratch.appendingPathComponent("wt")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try Data(".build/\nServer/\n".utf8).write(to: repo.appendingPathComponent(".gitignore"))
        try await git(["init", "-q", "-b", "main"], in: repo)
        try await git(["add", ".gitignore"], in: repo)
        try await git(
            ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "init"],
            in: repo)
        try await git(["worktree", "add", "-q", "-b", "wt", worktree.path], in: repo)
        let build = try makeBuild(in: worktree)
        let binary = worktree.appendingPathComponent("Server/zenterm-server")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: binary)
        let session = try #require(WorktreeServerSessions.session(of: build))
        let state = ServerIdentity.stateFolder(of: session, environment: environment)
        WorktreeServerSessions.record(build, session: session, environment: environment)
        let server = TerminalServer(executable: binary, session: session, environment: root.endpoint.environment)
        _ = try await server.liveTerminals()
        server.close()
        try #require(!root.serverProcesses().isEmpty, "the build's session never started")

        try await git(["worktree", "remove", worktree.path], in: repo)
        await sweep()

        await waitUntil("the session to stop", timeout: .seconds(10)) { root.serverProcesses().isEmpty }
        #expect(!FileManager.default.fileExists(atPath: state.path), "the session's state outlived it")
    }

    @Test func theSweepLeavesEverySessionWhoseBuildRemains() async throws {
        defer { root.end() }
        let kept = root.scratch.appendingPathComponent("kept")
        let built = try makeBuild(in: kept)
        let running = root.scratch.appendingPathComponent("running/.build/arm64-apple-macosx/debug/ZenTerm")
        let unrecorded = root.scratch.appendingPathComponent("unrecorded/.build/arm64-apple-macosx/debug/ZenTerm")
        let gone = root.scratch.appendingPathComponent("gone/.build/arm64-apple-macosx/debug/ZenTerm")
        let unmounted = URL(fileURLWithPath: "/Volumes/zenterm-absent-\(UUID().uuidString)/wt/.build/debug/ZenTerm")
        let loose = root.scratch.appendingPathComponent("loose/ZenTerm")
        try FileManager.default.createDirectory(
            at: loose.deletingLastPathComponent(), withIntermediateDirectories: true)
        for build in [built, running, gone, unmounted, loose] {
            WorktreeServerSessions.record(
                build, session: WorktreeServerSessions.flavor(of: build), environment: environment)
        }
        let unrecordedState = state(of: WorktreeServerSessions.flavor(of: unrecorded))
        let mislabeled = "build-00000000"
        WorktreeServerSessions.record(unrecorded, session: mislabeled, environment: environment)
        for named in ["default", "dev-app"] {
            try FileManager.default.createDirectory(at: state(of: named), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: unrecordedState, withIntermediateDirectories: true)

        let instances = root.scratch.appendingPathComponent("instances")
        try FileManager.default.createDirectory(at: instances, withIntermediateDirectories: true)
        let held = FlavorInstances(
            path: FlavorInstances.lockPath(of: WorktreeServerSessions.flavor(of: running), in: instances))
        try #require(held != nil)

        await sweep(instances: instances)
        withExtendedLifetime(held) {}

        let left = [
            "default", "dev-app", mislabeled, WorktreeServerSessions.flavor(of: built),
            WorktreeServerSessions.flavor(of: running), unrecordedState.lastPathComponent,
            WorktreeServerSessions.flavor(of: unmounted), WorktreeServerSessions.flavor(of: loose),
        ]
        for session in left {
            #expect(FileManager.default.fileExists(atPath: state(of: session).path), "the sweep removed \(session)")
        }
        #expect(
            !FileManager.default.fileExists(atPath: state(of: WorktreeServerSessions.flavor(of: gone)).path),
            "the sweep left the session whose build is gone")
    }

    private func state(of session: String) -> URL {
        ServerIdentity.stateFolder(of: session, environment: environment)
    }

    private func sweep(instances: URL? = nil) async {
        let environment = environment
        let instances = instances ?? root.scratch.appendingPathComponent("instances")
        await Task.detached {
            WorktreeServerSessions.endOrphaned(
                stoppingWith: TestServerRoot.executable, environment: environment, instances: instances)
        }.value
    }

    private func makeBuild(in worktree: URL) throws -> URL {
        let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        try FileManager.default.createDirectory(
            at: build.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: build.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        return build
    }

    private func git(_ arguments: [String], in directory: URL) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "core.hooksPath=/dev/null"] + arguments
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let status: Int32 = try await withCheckedThrowingContinuation { exited in
            process.terminationHandler = { exited.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                exited.resume(throwing: error)
            }
        }
        try #require(status == 0, "git \(arguments.joined(separator: " ")) failed")
    }
}
