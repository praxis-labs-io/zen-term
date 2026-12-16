import WorktreeKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm

final class MachineCommandTests: XCTestCase {
    private let air = Machine.remote("air")
    private let app = URL(fileURLWithPath: "/home/drew/code/app", isDirectory: true)
    private let package = URL(fileURLWithPath: "/home/drew/code/app/web", isDirectory: true)
    private var runner: FakeRunner!

    override func setUp() {
        super.setUp()
        GitRepoStatus.resetForTesting()
        runner = FakeRunner()
        let runner = runner!
        MachineCommand.runOverrideForTesting = { runner.answer($0) }
    }

    override func tearDown() {
        MachineCommand.runOverrideForTesting = nil
        MachineCommand.useRemoteTransport(nil)
        GitRepoStatus.resetForTesting()
        super.tearDown()
    }

    func test_refresh_readsBranchAndRootWithRevParseOnThePanesMachine() {
        runner.reply(facts, "\(app.path)/.git\n../\n\(app.path)\n\(sha)\nmain")

        var landed = 0
        GitRepoStatus.refresh([package], on: air) { landed += 1 }
        waitUntil(landed == 1, "the branch probe to land")

        XCTAssertEqual(GitRepoStatus.branch(package, on: air), "main")
        XCTAssertEqual(GitRepoStatus.repoRoot(package, on: air)?.path, app.path)
        XCTAssertNil(GitRepoStatus.known(package, on: .thisMac), "the same folder on this Mac is another folder")
        XCTAssertEqual(
            runner.ran.first,
            .init(
                machine: air, argv: facts, folder: package
            ))
        XCTAssertTrue(runner.ran.allSatisfy { $0.machine == air }, "\(runner.ran)")
    }

    func test_refresh_refusesTheMachinesHomeAsAnEnclosingRepo() {
        runner.reply(facts, "/home/drew/.git\n../../../\n/home/drew\n\(sha)\nmain")
        runner.reply(["pwd"], "/home/drew")

        var landed = 0
        GitRepoStatus.refresh([package], on: air) { landed += 1 }
        waitUntil(landed == 1, "the branch probe to land")

        XCTAssertEqual(GitRepoStatus.known(package, on: air), false, "dotfiles in the Air's home light up nothing")
        XCTAssertEqual(runner.ran.last, .init(machine: air, argv: ["pwd"], folder: nil))
    }

    func test_refresh_takesGitsRootWhenASymlinkInsideTheRepoMovedTheFolder() {
        let link = app.appendingPathComponent("link", isDirectory: true)
        runner.reply(facts, "\(app.path)/.git\n../../\n\(app.path)\n\(sha)\nmain")

        var landed = 0
        GitRepoStatus.refresh([link], on: air) { landed += 1 }
        waitUntil(landed == 1, "the branch probe to land")

        XCTAssertEqual(GitRepoStatus.repoRoot(link, on: air)?.path, app.path, "git counts up from the link's target")
    }

    func test_refreshChurn_runsStatusOnThePanesMachine() {
        runner.reply(facts, "\(app.path)/.git\n\n\(app.path)\n\(sha)\nmain")
        let status = ["git", "--no-optional-locks", "status", "--porcelain=v2", "--branch"]
        runner.reply(status, "# branch.ab +2 -1\n? loose.txt")

        var landed = 0
        GitRepoStatus.refreshChurn([app], on: air) { landed += 1 }
        waitUntil(landed == 1, "the churn probe to land")

        XCTAssertEqual(GitRepoStatus.churn(app, on: air), GitChurn(ahead: 2, behind: 1, untracked: 1))
        XCTAssertEqual(runner.ran.last, .init(machine: air, argv: status, folder: app))
    }

    func test_refreshWorktrees_listsThemOnThePanesMachine() {
        runner.reply(["git", "rev-parse", "--git-common-dir"], "/home/drew/code/app/.git")
        runner.reply(facts, "\(app.path)/.git\n\n\(app.path)\n\(sha)\nmain")
        let listing = ["git", "worktree", "list", "--porcelain", "-z"]
        runner.reply(
            listing,
            [
                "worktree /home/drew/code/app\0HEAD \(sha)\0branch refs/heads/main",
                "worktree /home/drew/.zenterm/worktrees/app/feat\0HEAD \(sha)\0branch refs/heads/feat",
            ].joined(separator: "\0\0") + "\0\0")

        var listed: WorktreeListing?
        GitRepoStatus.refreshWorktrees([app], on: air) { listed = try? $1.get() }
        waitUntil(listed != nil, "the worktree probe to land")

        XCTAssertEqual(
            listed?.worktrees,
            [
                Worktree(
                    path: URL(fileURLWithPath: "/home/drew/.zenterm/worktrees/app/feat"), branch: "feat", head: sha,
                    isLocked: false)
            ])
        XCTAssertEqual(listed?.commonDir?.path, "/home/drew/code/app/.git")
        XCTAssertEqual(GitRepoStatus.worktrees(app, on: air), listed)
        XCTAssertNil(GitRepoStatus.worktrees(app, on: .thisMac))
        XCTAssertTrue(runner.ran.contains(.init(machine: air, argv: listing, folder: app)), "\(runner.ran)")
        XCTAssertTrue(runner.ran.allSatisfy { $0.machine == air }, "\(runner.ran)")
    }

    func test_isRemoved_readsAFileCheckThatCouldNotRunAsPresent() {
        let checkout = URL(fileURLWithPath: "/home/drew/.zenterm/worktrees/app/feat", isDirectory: true)
        runner.fail(["test", "-e", checkout.appendingPathComponent(".git").path])

        XCTAssertFalse(WorktreeStore.isRemoved(at: checkout, on: air), "an unanswered check is no proof it is gone")

        runner.reply(["test", "-e", checkout.appendingPathComponent(".git").path], exitingWith: 1)
        XCTAssertTrue(WorktreeStore.isRemoved(at: checkout, on: air))
        XCTAssertEqual(
            runner.ran.last, .init(machine: air, argv: ["test", "-e", "\(checkout.path)/.git"], folder: nil))
    }

    func test_run_answersThroughTheRemoteTransport() throws {
        MachineCommand.runOverrideForTesting = nil
        let asked = OSAllocatedUnfairLock<[MachineCommand.Invocation]>(initialState: [])
        MachineCommand.useRemoteTransport { invocation in
            asked.withLock { $0.append(invocation) }
            return Subprocess.Output(status: 0, stdout: "main", stderr: "")
        }

        let output = try MachineCommand.run(["git", "branch"], in: app, on: air, timeout: 5).get()

        XCTAssertEqual(output.stdout, "main")
        XCTAssertEqual(asked.withLock { $0.map(\.argv) }, [["git", "branch"]])
        XCTAssertEqual(asked.withLock { $0.map(\.machine) }, [air])
    }

    func test_run_waitsForTheServersAnswerPastTheProgramsOwnTimeout() throws {
        MachineCommand.runOverrideForTesting = nil
        let asked = expectation(description: "the server is asked")
        let (answers, answer) = AsyncStream.makeStream(of: Subprocess.Output.self)
        MachineCommand.useRemoteTransport { _ in
            asked.fulfill()
            for await output in answers { return output }
            throw MachineCommand.NoServer(machine: "air")
        }
        let result = OSAllocatedUnfairLock<Result<Subprocess.Output, Error>?>(initialState: nil)
        let returned = expectation(description: "run returns")
        DispatchQueue.global().async {
            let output = MachineCommand.run(["git", "worktree", "add"], in: self.app, on: self.air, timeout: 0.001)
            result.withLock { $0 = output }
            returned.fulfill()
        }
        wait(for: [asked], timeout: 5)
        answer.yield(Subprocess.Output(status: 0, stdout: "added", stderr: ""))
        wait(for: [returned], timeout: 5)

        XCTAssertEqual(
            try result.withLock { $0 }?.get().stdout, "added",
            "the server ends the program and answers; a rollback before its answer would race the program")
    }

    func test_run_failsWithNoServerForAnotherMachine() {
        MachineCommand.runOverrideForTesting = nil

        let result = MachineCommand.run(["git", "status"], in: app, on: air, timeout: 5)

        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? MachineCommand.NoServer, MachineCommand.NoServer(machine: "air"))
        }
    }

    private let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"
    private let facts = [
        "git", "rev-parse", "--absolute-git-dir", "--show-cdup", "--show-toplevel", "HEAD", "--abbrev-ref", "HEAD",
    ]
}
