import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeCarry against real git and its real script, one test per command; WorktreeCarryTests holds the decisions.
nonisolated final class WorktreeCarryGitTests: XCTestCase {
    private var root: URL!
    private var repo: URL!
    private var worktree: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("worktree-carry-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        worktree = root.appendingPathComponent("tree", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    @concurrent
    func test_copy_ofAPartlyTrackedFolder_bringsTheIgnoredFilesAndLeavesTheTrackedOne() async throws {
        let log = repo.appendingPathComponent("log", isDirectory: true)
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: true)
        try GitFixture.write("keep\n", to: log.appendingPathComponent(".keep"))
        try GitFixture.write("log/*.log\n", to: repo.appendingPathComponent(".gitignore"))
        try GitFixture.run(["add", "."], in: repo)
        try GitFixture.run(["commit", "-m", "log"], in: repo)
        try GitFixture.write("a\n", to: log.appendingPathComponent("one.log"))
        try FileManager.default.createSymbolicLink(
            atPath: log.appendingPathComponent("latest.log").path, withDestinationPath: "one.log")
        try GitFixture.run(["worktree", "add", "-b", "side", worktree.path], in: repo)

        let report = WorktreeCarry.copy(["log"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["log"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(
            try String(contentsOf: worktree.appendingPathComponent("log/one.log"), encoding: .utf8),
            "a\n")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(
                atPath: worktree.appendingPathComponent("log/latest.log").path),
            "one.log", "the link itself has to come across, not what it points at")
        XCTAssertEqual(
            try GitFixture.run(["status", "--porcelain"], in: worktree), "",
            "the tracked .keep is the worktree's own, so the tree stays clean")
        XCTAssertEqual(WorktreeCarry.carried(["log", "gone"], in: worktree, on: .thisMac), ["log/"])
    }
}
