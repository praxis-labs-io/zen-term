import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class SubprocessTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        dir = try makeTempDir()
    }

    func test_aChildPastItsTimeout_isStoppedAndReportedAsAFailure() throws {
        let pidFile = dir.appendingPathComponent("pid")
        let started = Date()

        let result = Subprocess.run(
            URL(fileURLWithPath: "/bin/sh"), ["-c", "echo $$ > '\(pidFile.path)'; exec /bin/sleep 5"],
            timeout: 0.3)

        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        guard case .failure(let error) = result else { return XCTFail("expected the run to time out") }
        XCTAssertTrue(error is Subprocess.TimedOut)
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try XCTUnwrap(Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1, "the child is gone")
        XCTAssertEqual(errno, ESRCH)
    }

    func test_aGrandchildHoldingThePipesOpen_cannotOutlastTheTimeout() throws {
        let pidFile = dir.appendingPathComponent("grandchild")
        let started = Date()

        let result = Subprocess.run(
            URL(fileURLWithPath: "/bin/sh"), ["-c", "/bin/sleep 5 & echo $! > '\(pidFile.path)'"], timeout: 0.3)

        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        guard case .failure(let error) = result else { return XCTFail("expected the run to time out") }
        XCTAssertTrue(error is Subprocess.TimedOut)
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try XCTUnwrap(Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        waitUntil(kill(pid, 0) == -1, "the grandchild to be stopped with its parent", timeout: 1)
    }

    func test_aChildWithinItsTimeout_returnsItsOutput() throws {
        let script = "echo hi; echo err >&2; exit 3"
        let output = try Subprocess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", script], timeout: 5).get()

        XCTAssertEqual(output, Subprocess.Output(status: 3, stdout: "hi", stderr: "err"))
    }

    func test_aSaturatedGlobalPool_cannotStallTheRun() {
        let blockerCount = 128
        let release = DispatchSemaphore(value: 0)
        for _ in 0..<blockerCount {
            DispatchQueue.global(qos: .utility).async { release.wait() }
        }
        defer { for _ in 0..<blockerCount { release.signal() } }
        let finished = expectation(description: "the run returns")
        let result = ResultBox()
        let runner = Thread {
            result.value = Subprocess.run(
                URL(fileURLWithPath: "/bin/sh"), ["-c", "echo hi; echo err >&2"], timeout: 3)
            finished.fulfill()
        }

        runner.start()

        wait(for: [finished], timeout: 5)
        XCTAssertEqual(try result.value?.get(), Subprocess.Output(status: 0, stdout: "hi", stderr: "err"))
    }
}

nonisolated private final class ResultBox: @unchecked Sendable {
    var value: Result<Subprocess.Output, Error>?
}
