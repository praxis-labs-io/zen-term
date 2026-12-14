import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class ShellSessionTests: XCTestCase {
    private var fixture: Process?
    private var scratch: URL?

    override func tearDown() {
        if let leader = leaderPID {
            for pid in ShellSession.members(of: leader) { kill(pid, SIGKILL) }
        }
        fixture?.terminate()
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        super.tearDown()
    }

    private var leaderPID: pid_t?

    private func startSessionFixture() throws -> pid_t {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen269-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        scratch = dir
        let script = dir.appendingPathComponent("session.pl")
        let pidFile = dir.appendingPathComponent("leader.pid")
        try """
        POSIX::setsid() or die "setsid failed: $!";
        if (fork() == 0) {
            setpgrp(0, 0);
            open(my $f, '>', $ARGV[0]) or die $!;
            print $f getppid();
            close $f;
            exec('/bin/sleep', '931');
        }
        sleep 932;
        """.write(to: script, atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/perl -MPOSIX '\(script.path)' '\(pidFile.path)' & wait"]
        try p.run()
        fixture = p

        var leader: pid_t?
        waitUntil(
            {
                let text = (try? String(contentsOf: pidFile, encoding: .utf8)) ?? ""
                leader = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
                return leader != nil
            }(), "the fixture's child to report its leader from its own process group", timeout: 5)
        let resolved = try XCTUnwrap(leader, "fixture never reported a leader pid")
        leaderPID = resolved
        return resolved
    }

    func test_membersFindsProcessesOutsideTheLeadersProcessGroup() throws {
        let leader = try startSessionFixture()

        XCTAssertEqual(getsid(leader), leader, "fixture is not a session leader")

        let members = ShellSession.members(of: leader)
        XCTAssertTrue(members.contains(leader), "members missed the session leader itself")
        XCTAssertGreaterThanOrEqual(
            members.count, 2, "members missed the child parked in its own process group")
        XCTAssertFalse(members.contains(getpid()), "members must never include us")
    }

    func test_leaderChildrenIgnoresOrdinaryHelperSubprocesses() throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        helper.arguments = ["30"]
        try helper.run()
        defer { helper.terminate() }

        XCTAssertNotEqual(
            getsid(helper.processIdentifier), helper.processIdentifier,
            "a Foundation helper unexpectedly leads a session")
        XCTAssertFalse(
            ShellSession.leaderChildren().contains(helper.processIdentifier),
            "leaderChildren claimed a plain helper subprocess")
    }
}

extension ShellSessionTests {
    func test_reapKillsTheWholeSession() throws {
        let leader = try startSessionFixture()
        XCTAssertGreaterThanOrEqual(ShellSession.members(of: leader).count, 2)

        let swept = expectation(description: "sweep finished")
        ShellSessionReaper.shared.reap(session: leader)
        ShellSessionReaper.shared.drain(timeout: 3.0) { swept.fulfill() }
        wait(for: [swept], timeout: 5.0)

        XCTAssertTrue(
            ShellSession.members(of: leader).isEmpty,
            "session survived the sweep: \(ShellSession.members(of: leader))")
    }

    func test_drainRunsItsCompletionExactlyOnceWhenNothingIsPending() {
        let clock = ManualClock()
        let original = ShellSessionReaper.shared.expireDrain
        ShellSessionReaper.shared.expireDrain = { _ = clock.schedule(after: $0, $1) }
        defer { ShellSessionReaper.shared.expireDrain = original }
        var calls = 0

        ShellSessionReaper.shared.drain(timeout: 5) { calls += 1 }
        waitUntil(calls == 1, "the drain's reply")
        clock.advance(by: 5)

        XCTAssertEqual(calls, 1, "drain must reply exactly once")
    }
}
