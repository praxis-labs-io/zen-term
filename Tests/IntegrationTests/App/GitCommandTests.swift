import XCTest
import ZenTermTestSupport

@testable import WorktreeKit
@testable import ZenTerm

@MainActor
final class GitCommandTests: XCTestCase {
    func test_errorDescription_keepsTheFailureAndDropsThePreamble() {
        let failure = GitCommand.Failure(
            status: 128,
            stderr: """
                Preparing worktree (new branch 'test')
                fatal: cannot lock ref 'refs/heads/test': 'refs/heads/test/branch-test' exists; \
                cannot create 'refs/heads/test'
                """)

        XCTAssertEqual(
            failure.errorDescription,
            "Cannot lock ref 'refs/heads/test': 'refs/heads/test/branch-test' exists; "
                + "cannot create 'refs/heads/test'.")
    }

    func test_errorDescription_fallsBackToTheLastLine() {
        let failure = GitCommand.Failure(status: 1, stderr: "something went sideways\n")

        XCTAssertEqual(failure.errorDescription, "something went sideways")
    }

    func test_errorDescription_namesTheStatusWhenGitSaidNothing() {
        XCTAssertEqual(
            GitCommand.Failure(status: 128, stderr: "").errorDescription, "git exited with 128.")
    }

    private var dir: URL!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("git-command-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        GitCommand.Bound.secondsOverrideForTesting = nil
        try? FileManager.default.removeItem(at: dir)
    }

    func test_run_returnsTrimmedStdout() throws {
        let version = try GitCommand.run(["--version"], in: dir, on: .thisMac).get()

        XCTAssertTrue(version.hasPrefix("git version"))
        XCTAssertEqual(version, version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func test_run_surfacesStatusAndStderrOnFailure() {
        let result = GitCommand.run(["rev-parse", "HEAD"], in: dir, on: .thisMac)

        guard case .failure(let error) = result, let failure = error as? GitCommand.Failure else {
            return XCTFail("expected a failure outside a repository")
        }
        XCTAssertNotEqual(failure.status, 0)
        XCTAssertFalse(failure.stderr.isEmpty)
        XCTAssertTrue(failure.stderr.hasPrefix("fatal: "), "raw stderr is kept whole")
        XCTAssertEqual(
            failure.errorDescription,
            "Not a git repository (or any of the parent directories): .git.")
    }

    func test_run_readsOutputLargerThanAPipeBuffer() throws {
        let long = String(repeating: "line of output\n", count: 20_000)
        try long.write(to: dir.appendingPathComponent("big.txt"), atomically: true, encoding: .utf8)
        for args in [
            ["init", "--initial-branch=main"], ["config", "user.email", "test@example.com"],
            ["config", "user.name", "Test"], ["add", "."], ["commit", "-m", "big"],
        ] {
            _ = try GitCommand.run(args, in: dir, on: .thisMac).get()
        }

        let blob = try GitCommand.run(["show", "HEAD:big.txt"], in: dir, on: .thisMac).get()

        XCTAssertGreaterThan(blob.count, 65_536)
    }

    func test_run_doesNotDeadlockOnACommandThatFloodsStderr() throws {
        let repo = try XCTUnwrap(dir)
        _ = try GitCommand.run(["init", "--initial-branch=main"], in: repo, on: .thisMac).get()
        _ = try GitCommand.run(["config", "user.email", "test@example.com"], in: repo, on: .thisMac).get()
        _ = try GitCommand.run(["config", "user.name", "Test"], in: repo, on: .thisMac).get()
        _ = try GitCommand.run(["config", "core.autocrlf", "true"], in: repo, on: .thisMac).get()
        for index in 0..<1500 {
            try "line one\nline two\nline three\n".write(
                to: repo.appendingPathComponent("f\(index).txt"), atomically: true, encoding: .utf8)
        }

        let finished = expectation(description: "git add returns")
        var result: Result<String, Error>?
        DispatchQueue.global(qos: .userInitiated).async {
            result = GitCommand.run(["add", "."], in: repo, on: .thisMac)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 60)

        guard case .success = try XCTUnwrap(result) else {
            return XCTFail("git add should succeed despite the warnings")
        }
        let status = try GitCommand.run(["status", "--porcelain"], in: repo, on: .thisMac).get()
        XCTAssertEqual(status.split(separator: "\n").count, 1500, "every file was staged")
    }

    func test_run_stopsAGitThatNeverExits() throws {
        let dir = try XCTUnwrap(dir)
        try GitFixture.makeRepo(at: dir)
        try GitFixture.makeGitHang(in: dir)
        GitCommand.Bound.secondsOverrideForTesting = 0.5

        let finished = expectation(description: "git status returns")
        var result: Result<String, Error>?
        DispatchQueue.global(qos: .userInitiated).async {
            result = GitCommand.run(["status", "--porcelain"], in: dir, on: .thisMac)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)

        guard case .failure(let error) = try XCTUnwrap(result) else {
            return XCTFail("a git that never exits should fail")
        }
        XCTAssertEqual(error as? GitCommand.TimedOut, GitCommand.TimedOut(after: 0.5))
        XCTAssertTrue(error.localizedDescription.hasPrefix("git timed out after"))
    }

    func test_timedOut_namesTheBound() {
        XCTAssertEqual(GitCommand.TimedOut(after: 300).errorDescription, "git timed out after 5 minutes.")
        XCTAssertEqual(GitCommand.TimedOut(after: 30).errorDescription, "git timed out after 30 seconds.")
    }
}
