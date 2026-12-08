import XCTest

@testable import ZenTerm

// WorktreeCarry against real git, one test per git command it runs; WorktreeCarryTests holds the decisions.
final class WorktreeCarryGitTests: XCTestCase {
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

    func test_ignoredEntries_areRelativeToTheWorkspace_notTheRepoRoot() throws {
        let web = repo.appendingPathComponent("pkg/web/node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        try GitFixture.write("x\n", to: repo.appendingPathComponent("pkg/web/index.js"))
        try GitFixture.write("node_modules/\n", to: repo.appendingPathComponent(".gitignore"))
        try GitFixture.run(["add", "."], in: repo)
        try GitFixture.run(["commit", "-m", "pkg"], in: repo)
        try GitFixture.write("{}\n", to: web.appendingPathComponent("p.json"))

        let workspace = repo.appendingPathComponent("pkg/web", isDirectory: true)
        let catalog = try XCTUnwrap(WorktreeCarry.ignoredEntries(in: workspace, chosen: []))

        XCTAssertEqual(catalog.resting, ["node_modules"])
    }

    func test_copy_ofAPartlyTrackedFolder_bringsTheIgnoredFilesAndLeavesTheTrackedOne() throws {
        let log = repo.appendingPathComponent("log", isDirectory: true)
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: true)
        try GitFixture.write("keep\n", to: log.appendingPathComponent(".keep"))
        try GitFixture.write("log/*.log\n", to: repo.appendingPathComponent(".gitignore"))
        try GitFixture.run(["add", "."], in: repo)
        try GitFixture.run(["commit", "-m", "log"], in: repo)
        try GitFixture.write("a\n", to: log.appendingPathComponent("one.log"))
        try GitFixture.run(["worktree", "add", "-b", "side", worktree.path], in: repo)

        let report = WorktreeCarry.copy(["log"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, ["log"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(
            try String(contentsOf: worktree.appendingPathComponent("log/one.log"), encoding: .utf8),
            "a\n")
        XCTAssertEqual(
            try GitFixture.run(["status", "--porcelain"], in: worktree), "",
            "the tracked .keep is the worktree's own, so the tree stays clean")
    }

    func test_copy_doesNotTreatAGlobAsAMatchOnTrackedFiles() throws {
        try GitFixture.write("ignored\n", to: repo.appendingPathComponent("*.txt"))

        let report = WorktreeCarry.copy(["*.txt"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, ["*.txt"])
        XCTAssertEqual(report.skipped, [])
    }
}
