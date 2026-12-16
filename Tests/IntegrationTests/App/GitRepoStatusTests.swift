import XCTest
import ZenTermTestSupport

@testable import WorktreeKit
@testable import ZenTerm

@MainActor
final class GitRepoStatusTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        GitRepoStatus.resetForTesting()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-gitstatus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        GitRepoStatus.resetForTesting()
        MachineCommand.homeOverrideForTesting = nil
        GitCommand.Bound.secondsOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_refreshWorktrees_deliversTheCommonDirAndLinkedWorktreesOnMain() async throws {
        let repo = try GitFixture.makeRepo(at: root.appendingPathComponent("work", isDirectory: true))
        try GitFixture.run(
            ["worktree", "add", "-b", "probe", root.appendingPathComponent("wt").path], in: repo)

        var answered: (dir: URL, listing: WorktreeListing)?
        var onMain = false
        let landed = expectation(description: "the listing lands")
        GitRepoStatus.refreshWorktrees([repo], on: .thisMac) { dir, answer in
            onMain = Thread.isMainThread
            answered = (try? answer.get()).map { (dir, $0) }
            landed.fulfill()
        }
        await fulfillment(of: [landed], timeout: 20)

        XCTAssertTrue(onMain, "the cache and the rows are main-thread only")
        XCTAssertEqual(answered?.dir, repo.standardizedFileURL)
        XCTAssertEqual(answered?.listing.worktrees.compactMap(\.branch), ["probe"])
        let commonDir = try await withBlockingGit { WorktreeStore.commonDir(of: repo, on: .thisMac) }
        XCTAssertEqual(answered?.listing.commonDir, commonDir)
    }

    func test_refreshChurn_clearsCountsWhenAProbeStopsAnswering() throws {
        let repo = root.appendingPathComponent("real-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try GitFixture.run(["init", "-q"], in: repo)
        try Data("loose\n".utf8).write(to: repo.appendingPathComponent("untracked.txt"))

        var landed = 0
        GitRepoStatus.refreshChurn([repo], on: .thisMac) { landed += 1 }
        waitUntil(landed == 1, "the first probe to land")
        XCTAssertEqual(GitRepoStatus.churn(repo, on: .thisMac)?.untracked, 1)

        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git"))
        GitRepoStatus.refreshChurn([repo], on: .thisMac) { landed += 1 }
        waitUntil(landed == 2, "the second probe to land")

        XCTAssertNil(GitRepoStatus.churn(repo, on: .thisMac), "the stale count must not survive")
    }
}
