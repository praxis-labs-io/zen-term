import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// GitRepo's refusal of the home folder as an enclosing repo, on a stand-in git; GitRepoTests holds what git answers.
final class GitRepoHomeTests: XCTestCase {
    private var root: URL!
    private var runner: FakeRunner!

    override func setUpWithError() throws {
        try super.setUpWithError()
        runner = FakeRunner.install()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-githome-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        MachineCommand.homeOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeDir(_ name: String) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func test_repoRoot_refusesARepoAtHomeAsAnEnclosingRepo() throws {
        MachineCommand.homeOverrideForTesting = root
        runner.repo(at: root)
        let plain = try makeDir("notes")

        XCTAssertNil(
            GitRepo.repoRoot(for: plain, on: .thisMac), "dotfiles at home must not claim every folder under it")
    }

    func test_repoRoot_stillAnswersWhenHomeItselfIsTheWorkspace() throws {
        MachineCommand.homeOverrideForTesting = root
        runner.repo(at: root)

        XCTAssertEqual(GitRepo.repoRoot(for: root, on: .thisMac)?.path, root.standardizedFileURL.path)
    }

    func test_repoRoot_findsARepoBelowHome() throws {
        MachineCommand.homeOverrideForTesting = root
        let repo = try makeDir("Dev/thing")
        runner.repo(at: repo)

        XCTAssertEqual(GitRepo.repoRoot(for: repo, on: .thisMac)?.path, repo.standardizedFileURL.path)
    }
}
