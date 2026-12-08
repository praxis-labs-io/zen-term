import XCTest

@testable import ZenTerm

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

    func test_repoRoot_refusesARepoAtHomeAsAnEnclosingRepo() throws {
        MachineCommand.homeOverrideForTesting = root
        try GitFixture.makeRepo(at: root)
        let plain = try makeDir("notes")

        XCTAssertNil(
            GitRepo.repoRoot(for: plain, on: .thisMac), "dotfiles at home must not claim every folder under it")
    }

    func test_repoRoot_stillAnswersWhenHomeItselfIsTheWorkspace() throws {
        MachineCommand.homeOverrideForTesting = root
        try GitFixture.makeRepo(at: root)

        XCTAssertEqual(GitRepo.repoRoot(for: root, on: .thisMac)?.path, root.standardizedFileURL.path)
    }

    func test_repoRoot_findsARepoBelowHome() throws {
        MachineCommand.homeOverrideForTesting = root
        let repo = try makeRepo("Dev/thing")

        XCTAssertEqual(GitRepo.repoRoot(for: repo, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }

    func test_mirrored_landsOnTheSameFolderInTheOtherCheckout() throws {
        let repo = try makeRepo("mono")
        let package = try makeDir("mono/apps/rails")
        let checkout = try makeDir("wt")
        _ = try makeDir("wt/apps/rails")

        XCTAssertEqual(
            GitRepo.mirrored(package, from: repo, into: checkout)?.path,
            checkout.appendingPathComponent("apps/rails").standardizedFileURL.path)
    }

    func test_mirrored_isNilWhenTheFolderIsNotInThatCheckout() throws {
        let repo = try makeRepo("mono")
        let package = try makeDir("mono/apps/rails")
        let checkout = try makeDir("wt")

        XCTAssertNil(
            GitRepo.mirrored(package, from: repo, into: checkout),
            "the base branch may not have that folder, and the root is not a stand-in for it")
    }

    func test_mirrored_isTheCheckoutForTheRepoRootItself() throws {
        let repo = try makeRepo("mono")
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
        let facts = GitRepo.facts(at: repo, on: .thisMac)
        XCTAssertEqual(facts?.root.path, repo.standardizedFileURL.path, "a repo with no commits is still a repo")
        XCTAssertEqual(facts?.branch, "main")
    }

    func test_currentBranch_followsALinkedWorktree() throws {
        let repo = try makeRepo("main-checkout")
        let worktree = root.appendingPathComponent("worktree", isDirectory: true)
        try GitFixture.run(["worktree", "add", "-q", "-b", "side", worktree.path], in: repo)

        let head = try gitHead(of: worktree)
        XCTAssertEqual(
            GitRepo.facts(at: worktree, on: .thisMac), GitRepo.Facts(root: worktree, branch: "side", head: head))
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
            GitRepo.facts(at: package, on: .thisMac),
            GitRepo.Facts(root: repo, branch: String(head.prefix(7)), head: try gitHead(of: repo)))
    }

    func test_facts_readsTheRootOfAnUnbornRepoWithANewlineInItsName() throws {
        let repo = try GitFixture.makeEmptyRepo(at: root.appendingPathComponent("new\nrepo", isDirectory: true))
        let package = try makeDir("new\nrepo/apps")

        XCTAssertEqual(
            GitRepo.facts(at: package, on: .thisMac),
            GitRepo.Facts(root: repo, branch: "main", head: try gitHead(of: repo)))
    }

    func test_facts_nilOutsideARepo() throws {
        let plain = try makeDir("plain")
        XCTAssertNil(GitRepo.facts(at: plain, on: .thisMac))
        XCTAssertNil(GitRepo.facts(at: root.appendingPathComponent("does-not-exist"), on: .thisMac))
    }

    private func gitHead(of repo: URL) throws -> URL {
        let gitDir = try GitFixture.run(["rev-parse", "--absolute-git-dir"], in: repo)
        return URL(fileURLWithPath: gitDir, isDirectory: true).appendingPathComponent("HEAD")
    }
}
