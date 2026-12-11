import AppLog
import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import WorktreeKit
@testable import ZenTerm

// Removing a worktree ends the zen-server session its own build started, unless that build still runs; git is canned.
@Suite(
    .leakChecked,
    .serialized,
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"))
@MainActor
final class WorktreeRemovalSessionTests {
    private let git: FakeRunner
    private let root: TestServerRoot
    private let repo: URL
    private let worktree: Worktree
    private var program: Process?

    init() throws {
        root = try TestServerRoot()
        repo = root.scratch.appendingPathComponent("repo", isDirectory: true)
        let path = root.scratch.appendingPathComponent("worktrees/feat-x", isDirectory: true)
        worktree = Worktree(path: path, branch: "feat/x", head: "1111111", isLocked: false)
        do {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        } catch {
            root.end()
            throw error
        }
        git = FakeRunner.install()
        git.reply(["git", "worktree", "remove", "--force", path.path], in: repo)
        WorktreeServerSessions.environmentOverrideForTesting = ProcessInfo.processInfo.environment
            .merging(root.endpoint.environment) { $1 }
    }

    private func end() {
        program?.terminate()
        WorktreeServerSessions.environmentOverrideForTesting = nil
        MachineCommand.runOverrideForTesting = nil
        root.end()
    }

    @Test(arguments: [".build/arm64-apple-macosx/debug/ZenTerm", ".build/out/Products/Debug/ZenTerm"])
    func removalEndsTheSessionItsBuildRan_andRemovesItsState(layout: String) throws {
        defer { end() }
        let (build, session) = try buildWithServerSession(running: false, layout: layout)
        let state = ServerIdentity.stateFolder(of: session, environment: WorktreeServerSessions.environment)
        #expect(
            FileManager.default.fileExists(atPath: state.path),
            "zen-server no longer keeps a session's state where worktree removal removes it")
        let log = try buildLog(build)
        try #require(!root.serverProcesses().isEmpty, "the build's session never started")

        try WorktreeStore.remove(worktree, in: repo, on: .thisMac)

        #expect(git.ran.contains { $0.argv == ["git", "worktree", "remove", "--force", worktree.path.path] })
        #expect(root.serverProcesses() == [], "the build's session outlived its worktree")
        #expect(!FileManager.default.fileExists(atPath: state.path), "the build's session state outlived its worktree")
        #expect(!FileManager.default.fileExists(atPath: log.path), "the build's app log outlived its worktree")
    }

    @Test(arguments: [".build/arm64-apple-macosx/debug/ZenTerm", ".build/out/Products/Debug/ZenTerm"])
    func removalLeavesTheSessionOfABuildStillRunning(layout: String) throws {
        defer { end() }
        let (build, session) = try buildWithServerSession(running: true, layout: layout)
        let state = ServerIdentity.stateFolder(of: session, environment: WorktreeServerSessions.environment)
        let log = try buildLog(build)
        defer { try? FileManager.default.removeItem(at: log) }

        try WorktreeStore.remove(worktree, in: repo, on: .thisMac)

        #expect(git.ran.contains { $0.argv == ["git", "worktree", "remove", "--force", worktree.path.path] })
        #expect(!root.serverProcesses().isEmpty, "removal stopped a running build's session")
        #expect(FileManager.default.fileExists(atPath: state.path), "removal deleted a running build's session state")
        #expect(FileManager.default.fileExists(atPath: log.path), "removal deleted a running build's app log")
    }

    // The build's own app log, which only that build writes, so the test may create and remove it.
    private func buildLog(_ build: URL) throws -> URL {
        let sink = LogFileSink.standard(flavor: WorktreeServerSessions.flavor(of: build))
        sink.writeLine("a line the build wrote")
        return try #require(sink.fileURLs.first)
    }

    // A debug build in the worktree and its own server binary, whose build session runs under the test root.
    private func buildWithServerSession(running: Bool, layout: String) throws -> (build: URL, session: String) {
        let build = worktree.path.appendingPathComponent(layout)
        try FileManager.default.createDirectory(
            at: build.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: build)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", build.path]
        try sign.run()
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0)
        let binary = worktree.path.appendingPathComponent("Server/zenterm-server")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: binary, withDestinationURL: TestServerRoot.executable)
        let name = try #require(WorktreeServerSessions.session(of: build.resolvingSymlinksInPath()))
        let start = Process()
        start.executableURL = binary
        start.arguments = ["server", "start"]
        start.environment = WorktreeServerSessions.environment.merging(["HC_SESSION": name]) { $1 }
        start.standardOutput = FileHandle.nullDevice
        try start.run()
        start.waitUntilExit()
        try #require(start.terminationStatus == 0)
        if running {
            let sleeper = Process()
            sleeper.executableURL = build
            sleeper.arguments = ["60"]
            try sleeper.run()
            program = sleeper
        }
        return (build.resolvingSymlinksInPath(), name)
    }
}
