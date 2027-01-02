import Foundation
import ServerKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// Which recorded sessions the launch sweep ends, against a stand-in server that stops nothing.
@Suite(.leakChecked)
@MainActor
final class LaunchSweepScopeTests {
    private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-launch-sweep-\(UUID().uuidString)")
    private let environment: [String: String]

    init() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        environment = ProcessInfo.processInfo.environment.merging([
            "XDG_STATE_HOME": scratch.appendingPathComponent("s").path,
            "XDG_CONFIG_HOME": scratch.appendingPathComponent("c").path,
        ]) { $1 }
    }

    deinit {
        try? FileManager.default.removeItem(at: scratch)
    }

    @Test func theSweepLeavesEverySessionWhoseBuildRemains() async throws {
        let kept = scratch.appendingPathComponent("kept")
        let built = try makeWorktreeBuild(in: kept)
        let running = scratch.appendingPathComponent("running/.build/arm64-apple-macosx/debug/ZenTerm")
        let unrecorded = scratch.appendingPathComponent("unrecorded/.build/arm64-apple-macosx/debug/ZenTerm")
        let gone = scratch.appendingPathComponent("gone/.build/arm64-apple-macosx/debug/ZenTerm")
        let unmounted = URL(fileURLWithPath: "/Volumes/zenterm-absent-\(UUID().uuidString)/wt/.build/debug/ZenTerm")
        let loose = scratch.appendingPathComponent("loose/ZenTerm")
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

        let instances = scratch.appendingPathComponent("instances")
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

    private func sweep(instances: URL) async {
        let environment = environment
        await Task.detached {
            WorktreeServerSessions.endOrphaned(
                stoppingWith: URL(fileURLWithPath: "/usr/bin/true"), environment: environment, instances: instances)
        }.value
    }
}
