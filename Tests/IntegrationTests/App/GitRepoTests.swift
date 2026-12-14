import WorktreeKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm

@MainActor
final class GitRepoTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("git-repo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MachineCommand.homeOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
    }

    func test_repoRoot_walksUpToTheEnclosingRepo() throws {
        let repo = try makeRepo("mono")
        let package = try makeDir("mono/apps/rails")

        XCTAssertEqual(GitRepo.repoRoot(for: package, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }

    func test_mirrored_landsOnTheSameFolderInTheOtherCheckout() throws {
        let repo = try makeDir("mono")
        let package = try makeDir("mono/apps/rails")
        let checkout = try makeDir("wt")
        _ = try makeDir("wt/apps/rails")

        XCTAssertEqual(
            GitRepo.mirrored(package, from: repo, into: checkout)?.path,
            checkout.appendingPathComponent("apps/rails").standardizedFileURL.path)
    }

    func test_mirrored_isNilWhenTheFolderIsNotInThatCheckout() throws {
        let repo = try makeDir("mono")
        let package = try makeDir("mono/apps/rails")
        let checkout = try makeDir("wt")

        XCTAssertNil(
            GitRepo.mirrored(package, from: repo, into: checkout),
            "the base branch may not have that folder, and the root is not a stand-in for it")
    }

    func test_mirrored_isTheCheckoutForTheRepoRootItself() throws {
        let repo = try makeDir("mono")
        let checkout = try makeDir("wt")

        XCTAssertEqual(
            GitRepo.mirrored(repo, from: repo, into: checkout)?.path,
            checkout.standardizedFileURL.path)
        XCTAssertEqual(
            GitRepo.mirrored(repo, from: nil, into: checkout)?.path,
            checkout.standardizedFileURL.path)
    }

    private func makeDir(_ name: String) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeRepo(_ name: String) throws -> URL {
        try GitFixture.makeRepo(at: root.appendingPathComponent(name, isDirectory: true))
    }

    func test_currentBranch_readsTheCheckedOutBranch() throws {
        let repo = try makeRepo("on-main")
        XCTAssertEqual(GitRepo.currentBranch(repo, on: .thisMac), "main")
    }

    func test_currentBranch_keepsSlashesInsideTheBranchName() throws {
        let repo = try makeRepo("slashed")
        try GitFixture.run(["checkout", "-q", "-b", "feature/zen-450-branch"], in: repo)
        XCTAssertEqual(GitRepo.currentBranch(repo, on: .thisMac), "feature/zen-450-branch")
    }

    func test_currentBranch_shortensADetachedHead() throws {
        let repo = try makeRepo("detached")
        let head = try GitFixture.run(["rev-parse", "HEAD"], in: repo)
        try GitFixture.run(["checkout", "-q", "--detach"], in: repo)
        XCTAssertEqual(GitRepo.currentBranch(repo, on: .thisMac), String(head.prefix(7)))
    }

    func test_currentBranch_namesAnUnbornBranch() throws {
        let repo = try GitFixture.makeEmptyRepo(at: root.appendingPathComponent("unborn", isDirectory: true))
        let facts = GitRepo.probe(at: repo, on: .thisMac).facts
        XCTAssertEqual(facts?.root.path, repo.standardizedFileURL.path, "a repo with no commits is still a repo")
        XCTAssertEqual(facts?.branch, "main")
    }

    func test_currentBranch_followsALinkedWorktree() throws {
        let repo = try makeRepo("main-checkout")
        let worktree = root.appendingPathComponent("worktree", isDirectory: true)
        try GitFixture.run(["worktree", "add", "-q", "-b", "side", worktree.path], in: repo)

        let head = try gitHead(of: worktree)
        XCTAssertEqual(
            GitRepo.probe(at: worktree, on: .thisMac).facts, GitRepo.Facts(root: worktree, branch: "side", head: head))
    }

    func test_repoRoot_findsTheRepoThroughASymlinkInsideIt() throws {
        let repo = try makeRepo("linked")
        _ = try makeDir("linked/a/b")
        let link = repo.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: repo.appendingPathComponent("a/b", isDirectory: true))

        XCTAssertEqual(
            GitRepo.repoRoot(for: link, on: .thisMac)?.resolvingSymlinksInPath().path,
            repo.resolvingSymlinksInPath().path, "git counts the way up from the link's target, not the link")
    }

    func test_facts_keepsANewlineInsideTheRootsName() throws {
        let repo = try makeRepo("odd\nname")
        let package = try makeDir("odd\nname/apps")
        let head = try GitFixture.run(["rev-parse", "HEAD"], in: repo)
        try GitFixture.run(["checkout", "-q", "--detach"], in: repo)

        XCTAssertEqual(
            GitRepo.probe(at: package, on: .thisMac).facts,
            GitRepo.Facts(root: repo, branch: String(head.prefix(7)), head: try gitHead(of: repo)))
    }

    func test_facts_readsTheRootOfAnUnbornRepoWithANewlineInItsName() throws {
        let repo = try GitFixture.makeEmptyRepo(at: root.appendingPathComponent("new\nrepo", isDirectory: true))
        let package = try makeDir("new\nrepo/apps")

        XCTAssertEqual(
            GitRepo.probe(at: package, on: .thisMac).facts,
            GitRepo.Facts(root: repo, branch: "main", head: try gitHead(of: repo)))
    }

    func test_probe_readsAFolderOutsideARepo_asNotARepo() throws {
        let plain = try makeDir("plain")
        guard case .notARepo = GitRepo.probe(at: plain, on: .thisMac) else {
            return XCTFail("a plain folder read as \(GitRepo.probe(at: plain, on: .thisMac))")
        }
        let missing = root.appendingPathComponent("does-not-exist")
        guard case .notARepo = GitRepo.probe(at: missing, on: .thisMac) else {
            return XCTFail("a missing folder read as \(GitRepo.probe(at: missing, on: .thisMac))")
        }
    }

    func test_probe_startsGitInNoFolder_soAFolderGoneOnAnotherMachineReadsAsNotARepo() {
        let asked = OSAllocatedUnfairLock<[MachineCommand.Invocation]>(initialState: [])
        MachineCommand.runOverrideForTesting = { invocation in
            asked.withLock { $0.append(invocation) }
            return .success(
                Subprocess.Output(
                    status: 128, stdout: "", stderr: "fatal: cannot change to '/gone': No such file or directory"))
        }
        defer { MachineCommand.runOverrideForTesting = nil }
        let gone = URL(fileURLWithPath: "/gone", isDirectory: true)

        guard case .notARepo = GitRepo.probe(at: gone, on: .remote("air")) else {
            return XCTFail("a gone folder did not read as not a repo")
        }
        let invocation = asked.withLock { $0.first }
        XCTAssertNil(invocation?.folder, "the server refuses to start a run in a folder that is gone")
        XCTAssertEqual(Array(invocation?.argv.prefix(5) ?? []), ["env", "LC_ALL=C", "git", "-C", "/gone"])
    }

    func test_probe_readsAGitRefusalAsAFailure_notAsNoRepo() {
        let refusal = "fatal: detected dubious ownership in repository at '/srv/app'"
        MachineCommand.runOverrideForTesting = { _ in
            .success(Subprocess.Output(status: 128, stdout: "", stderr: refusal))
        }
        defer { MachineCommand.runOverrideForTesting = nil }

        guard case .failed(let error) = GitRepo.probe(at: URL(fileURLWithPath: "/srv/app"), on: .remote("air")) else {
            return XCTFail("git's refusal read as a folder outside a repo")
        }
        XCTAssertEqual(error as? GitCommand.Failure, GitCommand.Failure(status: 128, stderr: refusal))
    }

    func test_probe_readsAFolderGitMayNotEnterAsAFailure() {
        let refusal = "fatal: cannot change to '/srv/app': Permission denied"
        MachineCommand.runOverrideForTesting = { _ in
            .success(Subprocess.Output(status: 128, stdout: "", stderr: refusal))
        }
        defer { MachineCommand.runOverrideForTesting = nil }

        guard case .failed = GitRepo.probe(at: URL(fileURLWithPath: "/srv/app"), on: .remote("air")) else {
            return XCTFail("a folder git may not enter read as a folder outside a repo")
        }
    }

    func test_probe_readsGitsAnswerInTheCLocale_onAnotherMachine() {
        let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
        MachineCommand.runOverrideForTesting = { invocation in
            asked.withLock { $0 = invocation.argv }
            return .success(Subprocess.Output(status: 128, stdout: "", stderr: "fatal: not a git repository"))
        }
        defer { MachineCommand.runOverrideForTesting = nil }

        _ = GitRepo.probe(at: URL(fileURLWithPath: "/srv/app"), on: .remote("air"))

        XCTAssertEqual(Array(asked.withLock { $0 }.prefix(3)), ["env", "LC_ALL=C", "git"])
    }

    private func gitHead(of repo: URL) throws -> URL {
        let gitDir = try GitFixture.run(["rev-parse", "--absolute-git-dir"], in: repo)
        return URL(fileURLWithPath: gitDir, isDirectory: true).appendingPathComponent("HEAD")
    }
}
