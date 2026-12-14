import XCTest
import ZenTermTestSupport

@testable import WorktreeKit
@testable import ZenTerm

@MainActor
final class WorktreeCreationTests: XCTestCase {
    private var root: URL!
    private var repo: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worktree-creation-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.appendingPathComponent("worktrees", isDirectory: true)
        repo = try GitFixture.makeRepo(at: root.appendingPathComponent("repo", isDirectory: true))
        try GitFixture.write("SECRET=1\n", to: repo.appendingPathComponent(".env"))
    }

    override func tearDownWithError() throws {
        WorktreeStore.rootOverrideForTesting = nil
        GitCommand.Bound.secondsOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var target: RepoPickerOverlay.CreateTarget {
        RepoPickerOverlay.CreateTarget(
            workspace: Workspace(title: "Repo", path: repo, tabs: [], env: [:], carry: [".env", "missing"]),
            repo: repo)
    }

    private func create(
        _ request: WorktreeStore.Request, onPhase: ((String) -> Void)? = nil
    ) throws -> Result<WorktreeCreation.Created, Error> {
        var answer: Result<WorktreeCreation.Created, Error>?
        WorktreeCreation.start(request, from: target, onPhase: onPhase) { answer = $0 }
        waitUntil(answer != nil, "the create to finish", timeout: 10)
        return try XCTUnwrap(answer)
    }

    func test_reportsACopyPhasePerCarryEntry_andMirrorsTheEntry() throws {
        var phases: [String] = []

        let created = try create(.newBranch("feat/x", .defaultBranch), onPhase: { phases.append($0) }).get()

        waitUntil(phases.count == 2, "both phases to land on main")
        XCTAssertEqual(phases, ["Copying .env", "Copying missing"])
        XCTAssertEqual(created.workspace.title, "Repo: feat/x")
        XCTAssertEqual(created.origin.name, "feat/x")
        XCTAssertEqual(created.carry.carried, [".env"])
        XCTAssertTrue(GitFixture.exists(created.origin.path.appendingPathComponent(".env")))
    }

    func test_aWorkspaceGitCannotRead_failsBeforeAnyWorktreeIsMade() throws {
        let runner = FakeRunner.install()
        defer { MachineCommand.runOverrideForTesting = nil }
        let workspace = root.appendingPathComponent("workspace", isDirectory: true)
        runner.repo(at: repo)
        runner.fail(FakeRunner.factsArgv, in: workspace)
        let target = RepoPickerOverlay.CreateTarget(
            workspace: Workspace(title: "Repo", path: workspace, tabs: [], env: [:], carry: []), repo: repo)

        var answer: Result<WorktreeCreation.Created, Error>?
        WorktreeCreation.start(.newBranch("x", .defaultBranch), from: target) { answer = $0 }
        waitUntil(answer != nil, "the create to finish")

        guard case .failure(let error) = try XCTUnwrap(answer) else { return XCTFail("the create went on") }
        XCTAssertEqual(error as? MachineCommand.NoServer, MachineCommand.NoServer(machine: "air"))
        XCTAssertEqual(
            runner.ran.map(\.argv).filter { $0.first == "git" }, [FakeRunner.factsArgv],
            "git ran past the failed probe")
    }

    func test_aGitThatNeverExitsFailsTheCreateWithATimeout() throws {
        try GitFixture.makeGitHang(in: repo)
        GitCommand.Bound.secondsOverrideForTesting = 1

        let result = try create(.newBranch("hung", .defaultBranch))

        guard case .failure(let error) = result else { return XCTFail("a hung checkout should fail the create") }
        XCTAssertEqual(error as? GitCommand.TimedOut, GitCommand.TimedOut(after: 1))
        XCTAssertEqual(error.localizedDescription, "git timed out after 1 second.")
        XCTAssertFalse(try GitFixture.branches(in: repo).contains("hung"), "the claimed branch is rolled back")
    }
}
