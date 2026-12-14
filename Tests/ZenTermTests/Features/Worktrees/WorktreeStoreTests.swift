import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeStore's parsing and decisions on canned git output; WorktreeStoreGitTests runs each command against real git.
nonisolated final class WorktreeStoreTests: XCTestCase {
    private let mainHead = "1111111111111111111111111111111111111111"
    private let originMain = "2222222222222222222222222222222222222222"
    private let theirs = "3333333333333333333333333333333333333333"
    private let statusArgs = ["status", "--porcelain=v2", "--untracked-files=all", "-z"]
    private var runner: FakeRunner!
    private var root: URL!
    private var repo: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        runner = FakeRunner.install()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("worktree-store-\(UUID().uuidString)", isDirectory: true)
        repo = root.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.appendingPathComponent("worktrees", isDirectory: true)
        runner.repo(at: repo)
        listing(mainCheckout())
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], "origin/main")
        git(["rev-parse", "--verify", "--quiet", "origin/main^{commit}"], originMain)
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        WorktreeStore.rootOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    @concurrent
    func test_createExisting_landsOnABranchCheckedOutNowhere() async throws {
        cannedExisting("parked", at: theirs)
        cannedAdd("parked")

        let worktree = try WorktreeStore.create(existingBranch: "parked", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.branch, "parked")
        XCTAssertEqual(worktree.head, theirs)
        XCTAssertEqual(checkouts, [], "the main checkout stays where it is")
    }

    @concurrent
    func test_createExisting_leavesTheBranchAloneWhenTheAddFails() async throws {
        cannedExisting("parked", at: theirs)
        cannedAdd("parked")
        git(["worktree", "add", destination("parked").path, "parked"], exitingWith: 128)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "parked", in: repo, on: .thisMac))

        XCTAssertFalse(ranAny(["branch"]), "the branch is neither deleted nor moved")
        XCTAssertFalse(ranAny(["update-ref"]))
        XCTAssertTrue(
            ran(["worktree", "remove", "--force", destination("parked").path]), "no registration survives")
    }

    @concurrent
    func test_createExisting_refusesABranchThatIsNoLongerThere() async throws {
        git(["check-ref-format", "refs/heads/ghost"])

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "ghost", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .branchNotThere("ghost"))
        }
    }

    @concurrent
    func test_createExisting_refusesTheDefaultBranchWhenTheMainCheckoutIsOnIt() async throws {
        cannedExisting("main", at: mainHead)
        git(statusArgs)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "main", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError, .mainCheckoutOnDefaultBranch("main"))
        }
    }

    @concurrent
    func test_createExisting_refusesABranchAWorktreeAlreadyHas() async throws {
        let parked = destination("parked")
        listing(mainCheckout(), WorktreePorcelain.record(parked, head: theirs, branch: "parked"))
        cannedExisting("parked", at: theirs)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "parked", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .branchInWorktree("parked", at: asListed(parked)))
            XCTAssertEqual(error.localizedDescription, "parked already has a worktree at \(parked.path).")
        }
    }

    @concurrent
    func test_createExisting_refusesWhenTheMainCheckoutIsOnItAndDirty() async throws {
        listing(mainCheckout(on: "busy"))
        cannedExisting("busy", at: mainHead)
        cannedAdd("busy")
        status(modified("tracked.txt"), "? scratch.txt")

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError, .branchInMainCheckout("busy", uncommitted: 2))
        }
        XCTAssertEqual(checkouts, [], "the main checkout stays on busy")
        XCTAssertFalse(ranAny(["worktree", "add"]), "nothing written")
    }

    @concurrent
    func test_createExisting_countsEveryFileInAnUntrackedDirectory() async throws {
        listing(mainCheckout(on: "busy"))
        cannedExisting("busy", at: mainHead)
        status("? logs/a.log", "? logs/b.log", "? logs/c.log")

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError, .branchInMainCheckout("busy", uncommitted: 3))
        }
    }

    @concurrent
    func test_createExisting_putsTheMainCheckoutBackWhenTheAddFails() async throws {
        listing(mainCheckout(on: "busy"))
        cannedExisting("busy", at: mainHead)
        cannedAdd("busy")
        git(statusArgs)
        git(["show-ref", "--verify", "--quiet", "refs/heads/main"])
        git(["checkout", "main"])
        git(["checkout", "busy"])
        git(["worktree", "add", destination("busy").path, "busy"], exitingWith: 128)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac))

        XCTAssertEqual(
            checkouts, ["main", "busy"], "the main checkout is back on the branch it started on")
        XCTAssertTrue(ran(["worktree", "remove", "--force", destination("busy").path]))
    }

    @concurrent
    func test_createExisting_refusesWhenTheDefaultBranchIsItselfInAWorktree() async throws {
        listing(mainCheckout(on: "busy"), WorktreePorcelain.record(destination("main"), head: mainHead, branch: "main"))
        cannedExisting("busy", at: mainHead)
        git(statusArgs)
        git(["show-ref", "--verify", "--quiet", "refs/heads/main"])

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError,
                .defaultBranchInWorktree("busy", defaultBranch: "main"))
        }
        XCTAssertEqual(checkouts, [])
    }

    @concurrent
    func test_createExisting_refusesABranchNameGitWouldReadAsAnOption() async throws {
        cannedExisting("-m", at: mainHead)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "-m", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .invalidBranchName("-m"))
        }
    }

    @concurrent
    func test_createExisting_leavesTheMainCheckoutPutWhenTheFolderIsOccupied() async throws {
        listing(mainCheckout(on: "busy"))
        cannedExisting("busy", at: mainHead)
        git(statusArgs)
        git(["show-ref", "--verify", "--quiet", "refs/heads/main"])
        runner.reply(["mkdir", "-p", parent.path])
        try FileManager.default.createDirectory(at: destination("busy"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "busy", in: repo, on: .thisMac))

        XCTAssertEqual(checkouts, [])
    }

    @concurrent
    func test_holders_tellTheMainCheckoutFromAWorktree() async throws {
        let parked = destination("parked")
        listing(mainCheckout(), WorktreePorcelain.record(parked, head: theirs, branch: "parked"))

        let holders = WorktreeStore.holders(in: repo, on: .thisMac)

        XCTAssertEqual(holders["main"], .mainCheckout(asListed(repo)))
        XCTAssertEqual(holders["parked"], .worktree(asListed(parked)))
        XCTAssertNil(holders["nothing"])
    }

    @concurrent
    func test_createOptions_carryTheHolders() async throws {
        git(["for-each-ref", "--format=%(refname:short)", "refs/heads"], "main\nparked")

        let options = WorktreeStore.createOptions(in: repo, on: .thisMac)

        XCTAssertNotNil(options.holders["main"])
        XCTAssertNil(options.holders["parked"], "a branch checked out nowhere has no holder")
    }

    @concurrent
    func test_list_isEmptyForARepoWithNoWorktrees() async throws {
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac), [])
    }

    @concurrent
    func test_list_excludesTheMainCheckout() async throws {
        listing(
            mainCheckout(), WorktreePorcelain.record(destination("aaa"), head: originMain, branch: "aaa-sorts-first"))

        let listed = try WorktreeStore.list(in: repo, on: .thisMac)

        XCTAssertEqual(listed.map(\.branch), ["aaa-sorts-first"])
        XCTAssertFalse(listed.contains { $0.path.path == repo.path })
    }

    @concurrent
    func test_list_reportsAWorktreeMadeByHandOutsideTheStore() async throws {
        let elsewhere = root.appendingPathComponent("by-hand", isDirectory: true)
        listing(mainCheckout(), WorktreePorcelain.record(elsewhere, head: mainHead, branch: "hand"))

        let listed = try WorktreeStore.list(in: repo, on: .thisMac)

        XCTAssertEqual(listed.map(\.path), [asListed(elsewhere)])
        XCTAssertEqual(listed.first?.branch, "hand")
    }

    @concurrent
    func test_list_reportsADetachedWorktreeWithNoBranch() async throws {
        let detached = root.appendingPathComponent("detached", isDirectory: true)
        listing(mainCheckout(), WorktreePorcelain.record(detached, head: mainHead, branch: nil))

        let listed = try WorktreeStore.list(in: repo, on: .thisMac)

        XCTAssertEqual(listed.count, 1)
        XCTAssertNil(listed.first?.branch)
        XCTAssertEqual(listed.first?.head, mainHead)
    }

    @concurrent
    func test_list_withoutPruning_leavesTheRecordAlone() async throws {
        listing(
            mainCheckout(),
            WorktreePorcelain.record(
                destination("moved"), head: originMain, branch: "moved",
                "prunable gitdir file points to non-existent location"))

        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac, pruning: false), [])

        XCTAssertFalse(ranAny(["worktree", "prune"]), "the record survives a read")
    }

    @concurrent
    func test_list_throwsForADirectoryThatIsNotARepo() async throws {
        let plain = root.appendingPathComponent("plain", isDirectory: true)

        XCTAssertThrowsError(try WorktreeStore.list(in: plain, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .notARepo(plain))
        }
    }

    @concurrent
    func test_create_fromTheCurrentCheckout_cutsFromWhereTheRepoIsStanding() async throws {
        git(["rev-parse", "--verify", "--quiet", "HEAD"], theirs)
        cannedCreate("stacked", from: "HEAD", at: theirs)

        let worktree = try WorktreeStore.create(branch: "stacked", base: .currentCheckout, in: repo, on: .thisMac)

        XCTAssertEqual(worktree.head, theirs)
        XCTAssertNotEqual(worktree.head, originMain)
    }

    @concurrent
    func test_create_fromABranchAnotherWorktreeHasCheckedOut_stacksOnIt() async throws {
        git(["rev-parse", "--verify", "--quiet", "lower^{commit}"], theirs)
        cannedCreate("upper", from: theirs, at: theirs)

        let upper = try WorktreeStore.create(branch: "upper", base: .ref("lower"), in: repo, on: .thisMac)

        XCTAssertEqual(upper.head, theirs)
        XCTAssertEqual(checkouts, [], "lower stays checked out where it is")
    }

    @concurrent
    func test_create_fromACommit_cutsTheBranchThere() async throws {
        let prefix = String(theirs.prefix(9))
        git(["rev-parse", "--verify", "--quiet", "\(prefix)^{commit}"], theirs)
        cannedCreate("back", from: theirs, at: theirs)

        let worktree = try WorktreeStore.create(branch: "back", base: .ref(prefix), in: repo, on: .thisMac)

        XCTAssertEqual(worktree.head, theirs)
    }

    @concurrent
    func test_create_fromABaseThatIsNotThere_refusesAndMakesNoBranch() async throws {
        git(["check-ref-format", "refs/heads/orphan"])

        for base in ["ghost", "-q"] {
            XCTAssertThrowsError(try WorktreeStore.create(branch: "orphan", base: .ref(base), in: repo, on: .thisMac)) {
                error in
                XCTAssertEqual(error as? WorktreeStore.WorktreeError, .baseNotThere(base))
            }
        }
        XCTAssertFalse(ranAny(["branch"]))
        XCTAssertFalse(ranAny(["worktree", "add"]))
    }

    @concurrent
    func test_createOptions_inARepoWithNoRemote_nameTheLocalBranchForBothChoices() async throws {
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], exitingWith: 128)
        git(["rev-parse", "--verify", "--quiet", "HEAD"], mainHead)

        let options = WorktreeStore.createOptions(in: repo, on: .thisMac)

        XCTAssertEqual(options.defaultBase, options.currentBranch)
        XCTAssertNotNil(options.defaultBase)
    }

    @concurrent
    func test_create_fallsBackToOriginMainWhenOriginHeadIsUnset() async throws {
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], exitingWith: 128)
        git(["rev-parse", "--verify", "--quiet", "origin/main"], originMain)
        cannedCreate("fallback")

        let worktree = try WorktreeStore.create(branch: "fallback", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.head, originMain)
        XCTAssertTrue(ran(["branch", "--no-track", "--", "fallback", "origin/main"]))
    }

    @concurrent
    func test_create_fallsBackToLocalHeadInARepoWithNoRemote() async throws {
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], exitingWith: 128)
        git(["rev-parse", "--verify", "--quiet", "HEAD"], mainHead)
        cannedCreate("local", from: "HEAD", at: mainHead)

        let worktree = try WorktreeStore.create(branch: "local", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.head, mainHead)
        XCTAssertTrue(ran(["branch", "--no-track", "--", "local", "HEAD"]))
        XCTAssertTrue(ran(["worktree", "add", destination("local").path, "local"]))
    }

    @concurrent
    func test_create_putsTheWorktreeUnderTheRepoDirectory() async throws {
        cannedCreate("feature/zen-452-thing")

        let worktree = try WorktreeStore.create(branch: "feature/zen-452-thing", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.path.lastPathComponent, "feature-zen-452-thing")
        XCTAssertEqual(
            worktree.path.deletingLastPathComponent().lastPathComponent,
            WorktreeStore.directoryName(for: repo))
    }

    @concurrent
    func test_create_leavesTheNewBranchUntracked() async throws {
        cannedCreate("fresh")

        _ = try WorktreeStore.create(branch: "fresh", in: repo, on: .thisMac)

        XCTAssertTrue(ran(["branch", "--no-track", "--", "fresh", "origin/main"]))
    }

    @concurrent
    func test_create_refusesABranchThatAlreadyExists() async throws {
        cannedCreate("taken")
        git(["branch", "--no-track", "--", "taken", "origin/main"], exitingWith: 128)
        git(["show-ref", "--verify", "--quiet", "refs/heads/taken"])

        XCTAssertThrowsError(try WorktreeStore.create(branch: "taken", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .branchExists("taken"))
        }
        XCTAssertFalse(ranAny(["worktree", "add"]))
    }

    @concurrent
    func test_create_leavesNoBranchBehindWhenTheDestinationIsOccupied() async throws {
        let occupied = destination("blocked")
        cannedCreate("blocked")
        cannedRollback("blocked", at: originMain)
        runner.reply(["mkdir", occupied.path], exitingWith: 1)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        try GitFixture.write("", to: occupied.appendingPathComponent("squatter"))

        XCTAssertThrowsError(try WorktreeStore.create(branch: "blocked", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError, .destinationExists(occupied, branch: nil))
        }
        XCTAssertTrue(ran(["branch", "-D", "--", "blocked"]))
        XCTAssertTrue(GitFixture.exists(occupied.appendingPathComponent("squatter")))
        XCTAssertFalse(runner.ran.contains { $0.argv.first == "rm" })
    }

    @concurrent
    func test_create_rollsTheBranchBackWhenTheFolderCannotBeMade() async throws {
        cannedCreate("wedged")
        cannedRollback("wedged", at: originMain)
        runner.reply(["mkdir", "-p", parent.path], exitingWith: 1)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "wedged", in: repo, on: .thisMac))

        XCTAssertTrue(ran(["branch", "-D", "--", "wedged"]))
        XCTAssertFalse(ranAny(["worktree", "add"]))
    }

    @concurrent
    func test_create_fromAnAnnotatedTag_rollsTheBranchBackWhenTheFolderCannotBeMade() async throws {
        git(["rev-parse", "--verify", "--quiet", "v1^{commit}"], theirs)
        cannedCreate("tagged", from: theirs, at: theirs)
        cannedRollback("tagged", at: theirs)
        runner.reply(["mkdir", "-p", parent.path], exitingWith: 1)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "tagged", base: .ref("v1"), in: repo, on: .thisMac)) {
            error in
            guard case .commandFailed("mkdir", _) = error as? WorktreeStore.WorktreeError else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertTrue(ran(["branch", "-D", "--", "tagged"]))
    }

    @concurrent
    func test_create_throwsWhenTheRepoHasNoCommits() async throws {
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], exitingWith: 128)
        git(["rev-parse", "--verify", "--quiet", "origin/main^{commit}"], exitingWith: 128)
        git(["check-ref-format", "refs/heads/first"])

        XCTAssertThrowsError(try WorktreeStore.create(branch: "first", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .unbornHead(repo))
        }
        XCTAssertFalse(ranAny(["branch"]))
    }

    @concurrent
    func test_create_throwsForADirectoryThatIsNotARepo() async throws {
        let plain = root.appendingPathComponent("plain", isDirectory: true)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "x", in: plain, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .notARepo(plain))
        }
    }

    @concurrent
    func test_listAndCreate_showGitsOwnFailure_notNoRepository() async throws {
        runner.fail(FakeRunner.factsArgv)

        XCTAssertThrowsError(try WorktreeStore.list(in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? MachineCommand.NoServer, MachineCommand.NoServer(machine: "air"))
        }
        XCTAssertThrowsError(try WorktreeStore.create(branch: "x", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? MachineCommand.NoServer, MachineCommand.NoServer(machine: "air"))
        }
        XCTAssertThrowsError(try WorktreeStore.create(existingBranch: "x", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? MachineCommand.NoServer, MachineCommand.NoServer(machine: "air"))
        }
    }

    @concurrent
    func test_list_namesATimeout() async throws {
        runner.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())

        XCTAssertThrowsError(try WorktreeStore.list(in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? GitCommand.TimedOut, GitCommand.TimedOut(after: GitCommand.Bound.read.seconds))
        }
    }

    @concurrent
    func test_create_refusesABranchNameThatGitWouldReadAsAnOption() async throws {
        cannedCreate("-m")

        XCTAssertThrowsError(try WorktreeStore.create(branch: "-m", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .invalidBranchName("-m"))
        }
        XCTAssertEqual(gitRan, [Array(FakeRunner.factsArgv.dropFirst())], "nothing but the repo check ran")
    }

    @concurrent
    func test_create_refusesANameGitWouldNotTake() async throws {
        for name in ["bad..name", "has space", "ends.lock", ""] {
            XCTAssertThrowsError(try WorktreeStore.create(branch: name, in: repo, on: .thisMac), name) { error in
                XCTAssertEqual(error as? WorktreeStore.WorktreeError, .invalidBranchName(name), name)
            }
        }
        XCTAssertFalse(ranAny(["branch"]))
        XCTAssertEqual(
            gitRan.filter { $0.first == "check-ref-format" },
            ["bad..name", "has space", "ends.lock"].map { ["check-ref-format", "refs/heads/\($0)"] })
    }

    @concurrent
    func test_create_leavesABranchItDidNotCreateAlone() async throws {
        cannedCreate("raced")
        git(["branch", "--no-track", "--", "raced", "origin/main"], exitingWith: 128)
        git(["show-ref", "--verify", "--quiet", "refs/heads/raced"])

        XCTAssertThrowsError(try WorktreeStore.create(branch: "raced", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .branchExists("raced"))
        }
        XCTAssertFalse(ran(["branch", "-D", "--", "raced"]))
    }

    @concurrent
    func test_create_leavesABranchRacedOntoTheSameBaseAlone() async throws {
        cannedCreate("raced")
        git(["branch", "--no-track", "--", "raced", "origin/main"], exitingWith: 128)
        cannedRollback("raced", at: originMain)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "raced", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .branchExists("raced"))
        }
        XCTAssertFalse(ran(["branch", "-D", "--", "raced"]), "the same commit is no proof the branch is ours")
        XCTAssertFalse(ranAny(["worktree", "add"]))
    }

    @concurrent
    func test_create_leavesABranchTheAddMovedBehind() async throws {
        cannedCreate("moved")
        git(["worktree", "add", destination("moved").path, "moved"], exitingWith: 1)
        cannedRollback("moved", at: theirs)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "moved", in: repo, on: .thisMac)) { error in
            guard
                case .rollbackIncomplete(_, let leftBehind) =
                    try? XCTUnwrap(error as? WorktreeStore.WorktreeError)
            else { return XCTFail("expected rollbackIncomplete, got \(error)") }
            XCTAssertEqual(leftBehind, ["the branch moved"])
        }
        XCTAssertFalse(ran(["branch", "-D", "--", "moved"]))
    }

    @concurrent
    func test_create_leavesAFolderItDidNotMakeAlone() async throws {
        let theirFolder = destination("raced")
        cannedCreate("raced")
        cannedRollback("raced", at: originMain)
        runner.reply(["mkdir", theirFolder.path], exitingWith: 1)
        try FileManager.default.createDirectory(at: theirFolder, withIntermediateDirectories: true)
        try GitFixture.write("theirs\n", to: theirFolder.appendingPathComponent("tracked.txt"))

        XCTAssertThrowsError(try WorktreeStore.create(branch: "raced", in: repo, on: .thisMac)) { error in
            XCTAssertEqual(
                error as? WorktreeStore.WorktreeError, .destinationExists(theirFolder, branch: nil))
        }
        XCTAssertTrue(GitFixture.exists(theirFolder.appendingPathComponent("tracked.txt")))
        XCTAssertFalse(runner.ran.contains { $0.argv.first == "rm" })
        XCTAssertTrue(ran(["branch", "-D", "--", "raced"]), "our claim was given back")
    }

    @concurrent
    func test_remove_refusesALockedWorktree() async throws {
        let pinned = destination("pinned")
        listing(mainCheckout(), WorktreePorcelain.record(pinned, head: originMain, branch: "pinned", "locked"))
        let worktree = try XCTUnwrap(try WorktreeStore.list(in: repo, on: .thisMac).first)

        XCTAssertTrue(worktree.isLocked)
        XCTAssertThrowsError(try WorktreeStore.remove(worktree, in: repo, on: .thisMac)) { error in
            XCTAssertEqual(error as? WorktreeStore.WorktreeError, .isLocked(worktree.path))
        }
        XCTAssertFalse(ranAny(["worktree", "remove"]))
    }

    @concurrent
    func test_remove_leavesTheBranchAlone() async throws {
        let worktree = Worktree(path: destination("survivor"), branch: "survivor", head: originMain, isLocked: false)
        git(["worktree", "remove", "--force", worktree.path.path])

        try WorktreeStore.remove(worktree, in: repo, on: .thisMac)

        XCTAssertEqual(gitRan, [["worktree", "remove", "--force", worktree.path.path]])
    }

    @concurrent
    func test_state_ofAFreshWorktreeIsClean() async throws {
        let worktree = try madeWorktree("clean")
        git(statusArgs)
        git(lostCommits(besides: mainHead), "0")

        XCTAssertEqual(WorktreeStore.state(worktree, on: .thisMac), WorktreeState(files: [], lostCommits: 0))
        XCTAssertEqual(WorktreeStore.state(worktree, on: .thisMac)?.isClean, true)
    }

    @concurrent
    func test_state_listsEachFileWithItsStatus() async throws {
        let worktree = try madeWorktree("busy")
        let blob = "b4785957bc986dc39c629de9fac9df46972c00fc"
        status(
            "1 A. N... 000000 100644 100644 \(String(repeating: "0", count: 40)) \(blob) staged file.txt",
            modified("tracked.txt"), "? untracked.txt")
        git(lostCommits(besides: mainHead), "0")

        let state = try XCTUnwrap(WorktreeStore.state(worktree, on: .thisMac))

        XCTAssertEqual(
            state.files.sorted { $0.path < $1.path },
            [
                WorktreeFileChange(path: "staged file.txt", categories: [.staged]),
                WorktreeFileChange(path: "tracked.txt", categories: [.modified]),
                WorktreeFileChange(path: "untracked.txt", categories: [.untracked]),
            ])
        XCTAssertEqual(state.uncommitted, 3)
    }

    @concurrent
    func test_state_neverCountsCommitsOnABranch() async throws {
        let worktree = try madeWorktree("local-work")
        git(statusArgs)
        git(lostCommits(besides: mainHead), "0")

        let state = try XCTUnwrap(WorktreeStore.state(worktree, on: .thisMac))

        XCTAssertEqual(state.lostCommits, 0)
        XCTAssertTrue(state.isClean)
        XCTAssertTrue(ran(lostCommits(besides: mainHead)), "every ref, branches included, holds a commit")
    }

    @concurrent
    func test_state_countsCommitsOnlyADetachedHeadHolds() async throws {
        let detached = root.appendingPathComponent("detached", isDirectory: true)
        try FileManager.default.createDirectory(at: detached, withIntermediateDirectories: true)
        listing(mainCheckout(), WorktreePorcelain.record(detached, head: theirs, branch: nil))
        let worktree = Worktree(path: detached, branch: nil, head: "", isLocked: false)
        git(statusArgs)
        git(lostCommits(besides: mainHead), "2")

        XCTAssertEqual(WorktreeStore.state(worktree, on: .thisMac)?.lostCommits, 2)
        XCTAssertTrue(
            ran(lostCommits(besides: mainHead)), "the other checkouts' heads count as held, never its own")
    }

    @concurrent
    func test_state_readsHeadAtRemovalTime_notFromTheListing() async throws {
        let listed = try madeWorktree("moves-on")
        git(statusArgs)
        git(lostCommits(besides: mainHead), "1")

        XCTAssertEqual(listed.branch, "moves-on")
        XCTAssertEqual(WorktreeStore.state(listed, on: .thisMac)?.lostCommits, 1)
        XCTAssertFalse(gitRan.contains { $0.first == "rev-list" && $0.contains(listed.head) })
    }

    @concurrent
    func test_state_isNilWhenTheWorktreeCannotBeRead() async throws {
        let worktree = Worktree(path: destination("vanished"), branch: "vanished", head: originMain, isLocked: false)

        XCTAssertNil(WorktreeStore.state(worktree, on: .thisMac))
    }

    @concurrent
    func test_list_readsAWorktreeWhosePathHoldsANewline() async throws {
        let odd = root.appendingPathComponent("by\nhand", isDirectory: true)
        listing(mainCheckout(), WorktreePorcelain.record(odd, head: mainHead, branch: "odd"))

        let listed = try WorktreeStore.list(in: repo, on: .thisMac)

        XCTAssertEqual(listed.map(\.path), [asListed(odd)])
        XCTAssertEqual(listed.first?.branch, "odd")
    }

    @concurrent
    func test_create_fallsBackWhenOriginHeadNamesAMissingBranch() async throws {
        git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], "origin/trunk")
        git(["rev-parse", "--verify", "--quiet", "origin/main"], originMain)
        cannedCreate("recovered")

        let worktree = try WorktreeStore.create(branch: "recovered", in: repo, on: .thisMac)

        XCTAssertEqual(worktree.head, originMain)
        XCTAssertTrue(ran(["branch", "--no-track", "--", "recovered", "origin/main"]))
    }

    @concurrent
    func test_commonDir_matchesAHandMadeWorktreeAnywhere() async throws {
        let elsewhere = root.appendingPathComponent("by-hand", isDirectory: true)
        let gitDir = repo.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        runner.reply(["git", "rev-parse", "--git-common-dir"], ".git", in: repo)
        runner.reply(["git", "rev-parse", "--git-common-dir"], gitDir.resolvingSymlinksInPath().path, in: elsewhere)

        XCTAssertEqual(
            WorktreeStore.commonDir(of: elsewhere, on: .thisMac), WorktreeStore.commonDir(of: repo, on: .thisMac))
        XCTAssertNotNil(WorktreeStore.commonDir(of: repo, on: .thisMac))
    }

    @concurrent
    func test_commonDir_separatesASubmoduleFromItsSuperproject() async throws {
        let sub = repo.appendingPathComponent("sub", isDirectory: true)
        runner.reply(["git", "rev-parse", "--git-common-dir"], ".git", in: repo)
        runner.reply(
            ["git", "rev-parse", "--git-common-dir"], repo.appendingPathComponent(".git/modules/sub").path, in: sub)

        let answer = WorktreeStore.commonDir(of: sub, on: .thisMac)
        XCTAssertNotNil(answer)
        XCTAssertNotEqual(answer, WorktreeStore.commonDir(of: repo, on: .thisMac))
    }

    @concurrent
    func test_commonDir_isNilOutsideARepo() async throws {
        let plain = root.appendingPathComponent("not-a-repo", isDirectory: true)

        XCTAssertNil(WorktreeStore.commonDir(of: plain, on: .thisMac))
    }

    @concurrent
    func test_shouldPrune_isFalseWhenNothingIsPrunable() async throws {
        XCTAssertFalse(WorktreeStore.shouldPrune(WorktreePorcelain.listing([mainCheckout()]), on: .thisMac))
    }

    @concurrent
    func test_list_isEmptyInsideASubmodule() async throws {
        let sub = repo.appendingPathComponent("sub", isDirectory: true)
        runner.repo(at: sub)
        runner.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([WorktreePorcelain.record(sub, head: theirs, branch: nil)]), in: sub)

        XCTAssertNotNil(GitRepo.probe(at: sub, on: .thisMac).facts, "a submodule is reachable through the picker")
        XCTAssertEqual(try WorktreeStore.list(in: sub, on: .thisMac), [])
    }

    @concurrent
    func test_list_worksFromASubdirectoryOfTheRepo() async throws {
        let package = repo.appendingPathComponent("apps/rails", isDirectory: true)
        listing(mainCheckout(), WorktreePorcelain.record(destination("side"), head: originMain, branch: "side"))

        XCTAssertEqual(try WorktreeStore.list(in: package, on: .thisMac).compactMap(\.branch), ["side"])
    }

    @concurrent
    func test_create_fromASubdirectoryIsStoredAgainstTheRepoRoot() async throws {
        let package = try makePackage()
        cannedCreate("from-package")

        let worktree = try WorktreeStore.create(branch: "from-package", in: package, on: .thisMac)

        XCTAssertEqual(
            worktree.path.deletingLastPathComponent().lastPathComponent,
            WorktreeStore.directoryName(for: repo), "a worktree belongs to the repo, not the package")
        XCTAssertTrue(
            ran(["worktree", "add", worktree.path.path, "from-package"]),
            "the worktree is the whole repo, not a folder for the package")
    }

    @concurrent
    func test_createFromASubdirectory_carriesIntoTheMatchingFolder() async throws {
        let package = try makePackage()
        try GitFixture.write("secret\n", to: package.appendingPathComponent(".env"))
        let parent = Workspace(
            title: "rails", path: package, tabs: [],
            env: [:], carry: [".env"])
        cannedCreate("carried")
        untracked(".env")

        let worktree = try WorktreeStore.create(branch: "carried", in: package, on: .thisMac)
        try FileManager.default.createDirectory(
            at: worktree.path.appendingPathComponent("apps/rails"), withIntermediateDirectories: true)
        let files = FakeCarryFiles.install(on: runner)
        files.directory(package)
        files.file(package.appendingPathComponent(".env"))
        files.directory(worktree.path.appendingPathComponent("apps/rails"))
        let opened = RepoPickerOverlay.workspace(
            for: worktree, parent: parent, repoRoot: GitRepo.repoRoot(for: package, on: .thisMac))
        let report = WorktreeCarry.copy(
            parent.carry, from: parent.path, intoCheckout: worktree.path,
            repoRoot: GitRepo.repoRoot(for: package, on: .thisMac), on: .thisMac)

        XCTAssertEqual(report.carried, [".env"])
        XCTAssertEqual(
            files.copies.map { $0.map(\.to) }, [[worktree.path.appendingPathComponent("apps/rails/.env").path]],
            "carry lands beside the package, not at the repo root")
        XCTAssertEqual(opened.path.path, worktree.path.appendingPathComponent("apps/rails").path)
    }

    @concurrent
    func test_createFromASubdirectory_skipsCarryWhenTheBaseHasNoSuchFolder() async throws {
        let package = try makePackage()
        try GitFixture.write("secret\n", to: package.appendingPathComponent(".env"))
        let modules = package.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try GitFixture.write("dep\n", to: modules.appendingPathComponent("dep.js"))
        let parent = Workspace(
            title: "rails", path: package, tabs: [],
            env: [:], carry: [".env", "node_modules"])
        cannedCreate("predates")

        let worktree = try WorktreeStore.create(branch: "predates", in: package, on: .thisMac)
        try FileManager.default.createDirectory(at: worktree.path, withIntermediateDirectories: true)
        let report = WorktreeCarry.copy(
            parent.carry, from: parent.path, intoCheckout: worktree.path,
            repoRoot: GitRepo.repoRoot(for: package, on: .thisMac), on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [
                CarryReport.Skipped(name: ".env", reason: .workspaceNotInTheWorktree),
                CarryReport.Skipped(name: "node_modules", reason: .workspaceNotInTheWorktree),
            ])
        XCTAssertFalse(
            GitFixture.exists(worktree.path.appendingPathComponent(".env")),
            "nothing lands at the repo root in the folder's place")
        XCTAssertFalse(GitFixture.exists(worktree.path.appendingPathComponent("node_modules")))
        XCTAssertEqual(
            RepoPickerOverlay.workspace(
                for: worktree, parent: parent, repoRoot: GitRepo.repoRoot(for: package, on: .thisMac)
            ).path.path,
            worktree.path.standardizedFileURL.path, "the tab still opens at the worktree root")
    }

    @concurrent
    func test_createFromTheRepoRoot_stillCarries() async throws {
        try GitFixture.write("secret\n", to: repo.appendingPathComponent(".env"))
        let parent = Workspace(
            title: "work", path: repo, tabs: [],
            env: [:], carry: [".env"])
        cannedCreate("at-root")
        untracked(".env")

        let worktree = try WorktreeStore.create(branch: "at-root", in: repo, on: .thisMac)
        try FileManager.default.createDirectory(at: worktree.path, withIntermediateDirectories: true)
        let files = FakeCarryFiles.install(on: runner)
        files.directory(repo)
        files.file(repo.appendingPathComponent(".env"))
        files.directory(worktree.path)
        let report = WorktreeCarry.copy(
            parent.carry, from: parent.path, intoCheckout: worktree.path,
            repoRoot: GitRepo.repoRoot(for: repo, on: .thisMac), on: .thisMac)

        XCTAssertEqual(report.carried, [".env"], "the root workspace mirrors to the root, not a fallback")
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(files.copies.map { $0.map(\.to) }, [[worktree.path.appendingPathComponent(".env").path]])
    }

    @concurrent
    func test_create_fromInsideAWorktreeUsesTheRepoOneHome() async throws {
        cannedCreate("one")
        let first = try WorktreeStore.create(branch: "one", in: repo, on: .thisMac)
        runner.repo(at: first.path)
        cannedCreate("two")

        let second = try WorktreeStore.create(branch: "two", in: first.path, on: .thisMac)

        XCTAssertEqual(
            second.path.deletingLastPathComponent().lastPathComponent,
            WorktreeStore.directoryName(for: repo))
        XCTAssertEqual(second.path.deletingLastPathComponent(), first.path.deletingLastPathComponent())
    }

    @concurrent
    func test_create_rollsBackABranchCutFromABaseAheadOfTheCheckout() async throws {
        cannedCreate("behind")
        cannedRollback("behind", at: originMain)
        git(["worktree", "add", destination("behind").path, "behind"], exitingWith: 1)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "behind", in: repo, on: .thisMac))

        XCTAssertTrue(ran(["branch", "-D", "--", "behind"]), "no orphaned branch")
    }

    @concurrent
    func test_create_namesTheBranchAlreadyHoldingTheFolder() async throws {
        let folder = destination("feature-x")
        XCTAssertEqual(folder, destination("feature/x"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        listing(mainCheckout(), WorktreePorcelain.record(folder, head: originMain, branch: "feature/x"))
        cannedCreate("feature-x")
        cannedRollback("feature-x", at: originMain)
        runner.reply(["mkdir", folder.path], exitingWith: 1)

        XCTAssertThrowsError(try WorktreeStore.create(branch: "feature-x", in: repo, on: .thisMac)) { error in
            guard case .destinationExists(_, let branch) = error as? WorktreeStore.WorktreeError
            else { return XCTFail("expected destinationExists, got \(error)") }
            XCTAssertEqual(branch, "feature/x")
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "A worktree for feature/x already uses that folder name.")
        }
        XCTAssertTrue(ran(["branch", "-D", "--", "feature-x"]))
        XCTAssertFalse(ran(["branch", "-D", "--", "feature/x"]))
    }

    private var parent: URL {
        WorktreeStore.rootOverrideForTesting!.appendingPathComponent(
            WorktreeStore.directoryName(for: repo), isDirectory: true)
    }

    private func destination(_ branch: String) -> URL {
        parent.appendingPathComponent(WorktreeStore.slug(forText: branch), isDirectory: true)
    }

    private func asListed(_ url: URL) -> URL {
        URL(fileURLWithPath: url.path).standardizedFileURL
    }

    private func mainCheckout(on branch: String = "main") -> [String] {
        WorktreePorcelain.record(repo, head: mainHead, branch: branch)
    }

    private func listing(_ records: [String]...) {
        runner.reply(WorktreePorcelain.argv, WorktreePorcelain.listing(records))
    }

    private func git(_ args: [String], _ stdout: String = "", exitingWith status: Int32 = 0) {
        runner.reply(["git"] + args, stdout, exitingWith: status)
    }

    private func status(_ records: String...) {
        git(statusArgs, records.map { $0 + "\0" }.joined())
    }

    private func modified(_ path: String) -> String {
        let blob = "5626abf0f72e58d7a153368ba57db4c673c0e171"
        return "1 .M N... 100644 100644 100644 \(blob) \(blob) \(path)"
    }

    private func lostCommits(besides heads: String...) -> [String] {
        ["rev-list", "--count", "HEAD", "--not", "--glob=refs/*"] + heads
    }

    private func untracked(_ name: String) {
        git(["--literal-pathspecs", "ls-files", "-z", "--", name])
    }

    private func cannedCreate(_ branch: String, from ref: String = "origin/main", at oid: String? = nil) {
        git(["check-ref-format", "refs/heads/\(branch)"])
        git(["rev-parse", "\(ref)^{commit}"], oid ?? originMain)
        git(["branch", "--no-track", "--", branch, ref])
        cannedAdd(branch)
    }

    private func cannedExisting(_ branch: String, at head: String) {
        git(["check-ref-format", "refs/heads/\(branch)"])
        git(["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"])
        git(["rev-parse", "refs/heads/\(branch)"], head)
    }

    private func cannedAdd(_ branch: String) {
        runner.reply(["mkdir", "-p", parent.path])
        runner.reply(["mkdir", destination(branch).path])
        git(["worktree", "add", destination(branch).path, branch])
    }

    private func cannedRollback(_ branch: String, at oid: String) {
        git(["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"])
        git(["rev-parse", "--verify", "refs/heads/\(branch)"], oid)
        git(["branch", "-D", "--", branch])
    }

    private func madeWorktree(_ branch: String) throws -> Worktree {
        let path = destination(branch)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        listing(mainCheckout(), WorktreePorcelain.record(path, head: originMain, branch: branch))
        return Worktree(path: asListed(path), branch: branch, head: originMain, isLocked: false)
    }

    private func makePackage() throws -> URL {
        let package = repo.appendingPathComponent("apps/rails", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        return package
    }

    private var gitRan: [[String]] {
        runner.ran.map(\.argv).filter { $0.first == "git" }.map { Array($0.dropFirst()) }
    }

    private var checkouts: [String] {
        gitRan.filter { $0.first == "checkout" }.compactMap { $0.last }
    }

    private func ran(_ args: [String]) -> Bool { gitRan.contains(args) }

    private func ranAny(_ prefix: [String]) -> Bool { gitRan.contains { $0.starts(with: prefix) } }
}
