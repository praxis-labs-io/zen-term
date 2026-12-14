import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class OrphanWatcherTests: XCTestCase {
    private struct Session {
        let leader: pid_t
        let child: pid_t
    }

    private var fixtures: [Process] = []
    private var scratch: [URL] = []
    private var started: [Session] = []

    override func tearDown() {
        for session in started {
            kill(session.child, SIGKILL)
            kill(session.leader, SIGKILL)
        }
        for fixture in fixtures { fixture.terminate() }
        for url in scratch { try? FileManager.default.removeItem(at: url) }
        super.tearDown()
    }

    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    private static let sweepTimeout: TimeInterval = 8

    private func drainSweeps() {
        let drained = expectation(description: "every scheduled sweep finished")
        ShellSessionReaper.shared.drain(timeout: 5.0) { drained.fulfill() }
        wait(for: [drained], timeout: 8.0)
    }

    private func startSession(childSleep: Int) throws -> Session {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen269-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        scratch.append(dir)
        let script = dir.appendingPathComponent("session.pl")
        let pidFile = dir.appendingPathComponent("pids")
        try """
        POSIX::setsid() or die "setsid failed: $!";
        my $kid = fork();
        if ($kid == 0) { setpgrp(0, 0); exec('/bin/sleep', '\(childSleep)'); }
        open(my $f, '>', $ARGV[0]) or die $!;
        print $f "$$ $kid";
        close $f;
        sleep 999;
        """.write(to: script, atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/perl -MPOSIX '\(script.path)' '\(pidFile.path)' & wait"]
        try p.run()
        fixtures.append(p)

        var parsed: Session?
        waitUntil(
            {
                let text = (try? String(contentsOf: pidFile, encoding: .utf8)) ?? ""
                let parts = text.split(separator: " ").compactMap { pid_t($0) }
                if parts.count == 2 { parsed = Session(leader: parts[0], child: parts[1]) }
                return parsed != nil
            }(), "the fixture to report its pids", timeout: 5)
        let session = try XCTUnwrap(parsed, "fixture never reported its pids")
        started.append(session)
        XCTAssertEqual(getsid(session.leader), session.leader, "fixture does not lead a session")
        return session
    }

    func test_quitDrainWaitsForTheLedgerAndThenForTheSweep() throws {
        let session = try startSession(childSleep: 954)
        XCTAssertTrue(isAlive(session.child), "child never started")
        ShellSessionLedger.shared.record([session.leader])

        let polled = expectation(description: "the quit drain waits on the leader")
        polled.expectedFulfillmentCount = 5
        polled.assertForOverFulfill = false
        let original = ShellSessionReaper.shared.didPollForQuit
        ShellSessionReaper.shared.didPollForQuit = { polled.fulfill() }
        defer { ShellSessionReaper.shared.didPollForQuit = original }
        var completed = false
        let drained = expectation(description: "quit drain finished")
        ShellSessionReaper.shared.drainForQuit(timeout: 5.0) {
            completed = true
            drained.fulfill()
        }

        wait(for: [polled], timeout: 5.0)
        drainMainQueue()
        XCTAssertFalse(
            completed, "quit drain finished while a recorded session's leader was still alive")

        kill(session.leader, SIGKILL)
        wait(for: [drained], timeout: 10.0)
        XCTAssertFalse(
            isAlive(session.child), "quit drain finished before the session was swept")
    }

    func test_eachSessionIsSweptWhenItsOwnLeaderExits() throws {
        let first = try startSession(childSleep: 951)
        let second = try startSession(childSleep: 952)
        XCTAssertTrue(isAlive(first.child), "first child never started")
        XCTAssertTrue(isAlive(second.child), "second child never started")

        ShellSessionLedger.shared.record([first.leader, second.leader])

        kill(first.leader, SIGKILL)
        ShellSessionReaper.shared.reapOrphans()
        waitUntil(!isAlive(first.child), "the first session to be swept", timeout: Self.sweepTimeout)
        drainSweeps()

        XCTAssertTrue(
            isAlive(second.child), "second child died on its own, so this proves nothing")
        kill(second.leader, SIGKILL)

        waitUntil(
            !isAlive(second.child), "the second session to be swept by what still watches its leader",
            timeout: Self.sweepTimeout)
    }

    func test_quitSweepsAStragglerWhoseLeaderNeverExits() throws {
        let session = try startSession(childSleep: 955)
        XCTAssertTrue(isAlive(session.child), "child never started")
        ShellSessionLedger.shared.record([session.leader])

        let drained = expectation(description: "quit drain finished")
        let start = Date()
        ShellSessionReaper.shared.drainForQuit(timeout: 1.0) { drained.fulfill() }
        wait(for: [drained], timeout: 10.0)

        XCTAssertLessThan(
            Date().timeIntervalSince(start), 5.0, "quit drain ran far past its budget")
        waitUntil(
            !isAlive(session.child), "the session to be swept after quit's drain, with its leader gone",
            timeout: Self.sweepTimeout)
    }
}
