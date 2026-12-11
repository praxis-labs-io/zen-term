import Foundation
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// Which server a quit leaves running for a worktree build, so its panes count as work only when the session ends.
@Suite(.leakChecked)
struct ServerKeptByQuitTests {
    private let worktree = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-kept-by-quit-\(UUID().uuidString)/wt")
    private var build: URL { worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm") }
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: "s")

    private func kept(isOnlyInstance: Bool = true) -> TerminalServer? {
        WorktreeServerSessions.serverKeptByQuit(
            server, build: build, bundleURL: build.deletingLastPathComponent(),
            session: WorktreeServerSessions.session(of: build), isOnlyInstance: isOnlyInstance)
    }

    @Test func aBuildWhoseWorktreeExists_keepsItsServer() throws {
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: worktree.deletingLastPathComponent()) }

        #expect(kept() === server)
    }

    @Test func aBuildWhoseWorktreeIsGone_keepsNoServer() {
        #expect(kept() == nil)
    }

    @Test func aBuildWhoseWorktreeIsGone_keepsItsServerWhileAnotherInstanceRuns() {
        #expect(kept(isOnlyInstance: false) === server)
    }

    @Test func aBuildOutsideAWorktree_keepsItsServer() {
        #expect(
            WorktreeServerSessions.serverKeptByQuit(
                server, build: URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/ZenTerm"),
                bundleURL: URL(fileURLWithPath: "/Applications/ZenTerm.app"), session: nil, isOnlyInstance: true)
                === server)
    }
}
