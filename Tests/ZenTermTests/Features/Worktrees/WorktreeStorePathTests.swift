import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeStore's path and volume answers, which read the disk and run no git; WorktreeStoreTests and WorktreeStoreGitTests hold the git ones.
final class WorktreeStorePathTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = FakeRunner.install()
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
