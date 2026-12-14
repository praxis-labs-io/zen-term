import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeCarry against real git and its real script, one test per command; WorktreeCarryTests holds the decisions.
@MainActor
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

    func test_copy_doesNotTreatAGlobAsAMatchOnTrackedFiles_andChecksEachEntryOnTheDisk() throws {
        try GitFixture.write("ignored\n", to: repo.appendingPathComponent("*.txt"))
        for folder in [".claude", "node_modules/pkg"] {
            try FileManager.default.createDirectory(
                at: repo.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try GitFixture.write("{}\n", to: repo.appendingPathComponent(".claude/settings.local.json"))
        let shared = root.appendingPathComponent("shared.env")
        try GitFixture.write("secret\n", to: shared)
        try FileManager.default.createSymbolicLink(
            at: repo.appendingPathComponent(".env"), withDestinationURL: shared)
        let locked = repo.appendingPathComponent("node_modules/pkg/locked.txt")
        try GitFixture.write("fine\n", to: repo.appendingPathComponent("node_modules/pkg/fine.txt"))
        try GitFixture.write("locked\n", to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        }

        let report = WorktreeCarry.copy(
            ["*.txt", ".claude/settings.local.json", ".env", "node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["*.txt", ".claude/settings.local.json"], "the script makes the missing parent")
        XCTAssertEqual(report.skipped.map(\.name), [".env", "node_modules"])
        XCTAssertEqual(report.skipped.first?.reason, .leavesTheWorkspace, "the link resolves outside the workspace")
        XCTAssertEqual(report.skipped.last?.reason, .copyFailed("Permission denied"))
        XCTAssertFalse(GitFixture.exists(worktree.appendingPathComponent(".env")))
        XCTAssertFalse(
            GitFixture.exists(worktree.appendingPathComponent("node_modules")),
            "a half-copied entry has to be taken back, not left for a package manager to find")
        XCTAssertEqual(
            try String(contentsOf: worktree.appendingPathComponent(".claude/settings.local.json"), encoding: .utf8),
            "{}\n")
    }
}
