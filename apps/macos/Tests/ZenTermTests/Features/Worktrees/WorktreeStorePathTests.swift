import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeStore's path and volume answers, with canned git where a create needs one; WorktreeStoreTests and WorktreeStoreGitTests hold the git ones.
nonisolated final class WorktreeStorePathTests: XCTestCase {
    private var root: URL!
    private var runner: FakeRunner!
    // Its own name, because a remote home stays cached for the process.
    private let machine = Machine.remote("worktree-paths-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try super.setUpWithError()
        runner = FakeRunner.install()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("worktree-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_aCheckoutReadsRemovedOnceItsGitFileIsGone() throws {
        let checkout = root.appendingPathComponent("checkout", isDirectory: true)
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        try "gitdir: elsewhere".write(to: checkout.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertFalse(WorktreeStore.isRemoved(at: checkout, on: .thisMac))

        try FileManager.default.removeItem(at: checkout.appendingPathComponent(".git"))

        XCTAssertTrue(
            WorktreeStore.isRemoved(at: checkout, on: .thisMac),
            "a stray write can bring the folder back, never the .git")
    }

    func test_aCheckoutOnAnUnmountedVolume_isNeverReadAsRemoved() {
        let checkout = URL(fileURLWithPath: "/Volumes/zenterm-no-such-volume-\(UUID().uuidString)/checkout")

        XCTAssertFalse(WorktreeStore.isRemoved(at: checkout, on: .thisMac))
    }

    func test_shouldPrune_refusesAPrunableWorktreeOnAnAbsentVolume() {
        let absent = "/Volumes/\(UUID().uuidString)/code/wt"

        XCTAssertFalse(WorktreeStore.shouldPrune(prunableListing(for: absent), on: .thisMac))
    }

    func test_shouldPrune_allowsAPrunableWorktreeOnThisVolume() {
        let here = root.appendingPathComponent("deleted", isDirectory: true).path

        XCTAssertTrue(WorktreeStore.shouldPrune(prunableListing(for: here), on: .thisMac))
    }

    func test_shouldPrune_allowsAPrunableWorktreeOnAMountedVolume() throws {
        let mounted = try XCTUnwrap(
            try FileManager.default.contentsOfDirectory(atPath: "/Volumes").first)

        XCTAssertTrue(WorktreeStore.shouldPrune(prunableListing(for: "/Volumes/\(mounted)/wt"), on: .thisMac))
    }

    func test_directoryName_differsForReposWhoseFoldersShareAName() throws {
        let one = root.appendingPathComponent("a/app", isDirectory: true)
        let two = root.appendingPathComponent("b/app", isDirectory: true)

        XCTAssertTrue(WorktreeStore.directoryName(for: one).hasPrefix("app-"))
        XCTAssertNotEqual(
            WorktreeStore.directoryName(for: one), WorktreeStore.directoryName(for: two))
    }

    // Every existing worktree folder is named by this suffix, so any change to it strands them.
    func test_directoryName_endsInTheFirstFourBytesOfTheRepoPathsSHA256() {
        let repo = URL(fileURLWithPath: "/Users/someone/code/My App", isDirectory: true)

        XCTAssertEqual(WorktreeStore.directoryName(for: repo), "my-app-946a8030")
    }

    func test_slug_makesOnePathSegmentFromABranchName() {
        XCTAssertEqual(WorktreeStore.slug(forText: "feature/zen-452"), "feature-zen-452")
        XCTAssertEqual(WorktreeStore.slug(forText: "Fix: The Thing"), "fix-the-thing")
        XCTAssertEqual(WorktreeStore.slug(forText: "///"), "worktree")
    }

    func test_root_isTheWorktreesFolderUnderThisMacsHome() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        XCTAssertEqual(WorktreeStore.root(on: .thisMac)?.path, "\(home)/.zenterm/worktrees")
    }

    func test_root_isTheWorktreesFolderUnderTheHomeThatMachineReports() {
        for (home, expected) in [
            ("/home/drew", "/home/drew/.zenterm/worktrees"),
            ("/Users/Ada Lovelace", "/Users/Ada Lovelace/.zenterm/worktrees"),
            ("/Users/zoë", "/Users/zoë/.zenterm/worktrees"),
            ("/", "/.zenterm/worktrees"),
        ] {
            runner.reply(["pwd"], home)

            let answer = WorktreeStore.root(on: .remote("worktree-paths-\(UUID().uuidString)"))

            XCTAssertEqual(answer?.path, expected)
            XCTAssertEqual(answer?.hasDirectoryPath, true)
        }
    }

    func test_root_isUnavailableWhenTheMachineDoesNotReportAnAbsoluteHome() {
        runner.fail(["pwd"])
        XCTAssertNil(WorktreeStore.root(on: machine))

        for home in ["", "drew", "~"] {
            runner.reply(["pwd"], home)
            XCTAssertNil(WorktreeStore.root(on: machine), home)
        }
    }

    func test_root_createsNothing() throws {
        runner.reply(["pwd"], root.path)

        XCTAssertEqual(WorktreeStore.root(on: machine)?.path, "\(root.path)/.zenterm/worktrees")

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        XCTAssertEqual(runner.ran, [Ran(machine: machine, argv: ["pwd"], folder: nil)])
    }

    @concurrent
    func test_create_putsTheCheckoutUnderThatMachinesHome() async throws {
        runner.reply(["pwd"], "/home/drew")
        let repo = cannedRepo()
        let parent = "/home/drew/.zenterm/worktrees/\(WorktreeStore.directoryName(for: repo))"
        runner.reply(["mkdir", "-p", parent])
        runner.reply(["mkdir", "\(parent)/feature-x"])
        runner.reply(["git", "worktree", "add", "\(parent)/feature-x", "feature/x"])

        let worktree = try WorktreeStore.create(branch: "feature/x", in: repo, on: machine)

        XCTAssertEqual(worktree.path.path, "\(parent)/feature-x")
        XCTAssertTrue(runner.ran.allSatisfy { $0.machine == machine }, "\(runner.ran)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent), "a remote path is never made on this Mac")
    }

    @concurrent
    func test_create_withNoKnownHome_makesNoFolderAndTakesTheBranchBack() async throws {
        runner.fail(["pwd"])
        let repo = cannedRepo()
        runner.reply(["git", "show-ref", "--verify", "--quiet", "refs/heads/feature/x"])
        runner.reply(["git", "rev-parse", "--verify", "refs/heads/feature/x"], originMain)
        runner.reply(["git", "branch", "-D", "--", "feature/x"])

        XCTAssertThrowsError(try WorktreeStore.create(branch: "feature/x", in: repo, on: machine)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .homeUnknown)
        }

        let ran = runner.ran.map(\.argv)
        XCTAssertFalse(ran.contains { $0.first == "mkdir" }, "\(ran)")
        XCTAssertTrue(ran.contains(["git", "branch", "-D", "--", "feature/x"]), "\(ran)")
    }

    private let originMain = "2222222222222222222222222222222222222222"

    private func cannedRepo() -> URL {
        let repo = URL(fileURLWithPath: "/home/drew/code/app", isDirectory: true)
        runner.repo(at: repo)
        runner.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([WorktreePorcelain.record(repo, head: originMain, branch: "main")]))
        runner.reply(["git", "check-ref-format", "refs/heads/feature/x"])
        runner.reply(["git", "symbolic-ref", "--short", "refs/remotes/origin/HEAD"], "origin/main")
        runner.reply(["git", "rev-parse", "--verify", "--quiet", "origin/main^{commit}"], originMain)
        runner.reply(["git", "rev-parse", "origin/main^{commit}"], originMain)
        runner.reply(["git", "branch", "--no-track", "--", "feature/x", "origin/main"])
        return repo
    }

    private func prunableListing(for path: String) -> String {
        let zeros = String(repeating: "0", count: 40)
        return WorktreePorcelain.listing([
            WorktreePorcelain.record(root.appendingPathComponent("repo"), head: zeros, branch: "main"),
            WorktreePorcelain.record(
                URL(fileURLWithPath: path), head: zeros, branch: nil,
                "prunable gitdir file points to non-existent location"),
        ])
    }
}
