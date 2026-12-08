import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class GitRepoStatusProbeTests: XCTestCase {
    private let air = Machine.remote("air")
    private let facts = [
        "git", "rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel", "HEAD", "--abbrev-ref", "HEAD",
    ]
    private let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"
    private var runner: FakeRunner!
    private var clock: ManualClock!
    private var originalClock: MainClock!
    private var repo: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        GitRepoStatus.resetForTesting()
        runner = FakeRunner()
        let runner = runner!
        MachineCommand.runOverrideForTesting = { runner.answer($0) }
        clock = ManualClock()
        originalClock = WindowController.clock
        WindowController.clock = clock
        repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: head, atomically: true, encoding: .utf8)
        try stampHead(at: 1)
    }

    override func tearDown() {
        MachineCommand.runOverrideForTesting = nil
        WindowController.clock = originalClock
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: repo)
        super.tearDown()
    }

    private var head: URL { repo.appendingPathComponent(".git/HEAD") }

    private var revParses: Int { runner.ran.filter { $0.argv == facts }.count }

    private func stampHead(at seconds: TimeInterval) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceReferenceDate: seconds)], ofItemAtPath: head.path)
    }

    private func refresh(_ folder: URL, on machine: Machine) {
        var landed = false
        GitRepoStatus.refresh([folder], on: machine) { landed = true }
        waitUntil(landed, "the branch probe to land")
    }

    func test_thisMac_runsNoGitWhileTheHeadFileKeepsItsTime() {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")

        refresh(repo, on: .thisMac)
        clock.advance(by: 60)
        refresh(repo, on: .thisMac)
        refresh(repo, on: .thisMac)

        XCTAssertEqual(revParses, 1)
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "main")
    }

    func test_thisMac_rerunsGitWhenTheHeadFileChanges() throws {
        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nmain")
        refresh(repo, on: .thisMac)

        runner.reply(facts, "\(repo.path)/.git\n\n\(repo.path)\n\(sha)\nfeature")
        try stampHead(at: 2)
        refresh(repo, on: .thisMac)

        XCTAssertEqual(revParses, 2)
        XCTAssertEqual(GitRepoStatus.branch(repo, on: .thisMac), "feature")
    }

    func test_remote_rerunsGitOnlyAfterTheIntervalOrInANewFolder() {
        let app = URL(fileURLWithPath: "/home/drew/app", isDirectory: true)
        let web = URL(fileURLWithPath: "/home/drew/web", isDirectory: true)
        runner.reply(facts, "/home/drew/app/.git\n\n/home/drew/app\n\(sha)\nmain")

        refresh(app, on: air)
        clock.advance(by: WindowController.remoteBranchProbeInterval - 1)
        refresh(app, on: air)
        XCTAssertEqual(runner.ran.filter { $0.argv == facts }.map(\.folder), [app])

        refresh(web, on: air)
        clock.advance(by: 1)
        refresh(app, on: air)
        XCTAssertEqual(runner.ran.filter { $0.argv == facts }.map(\.folder), [app, web, app])
    }
}
