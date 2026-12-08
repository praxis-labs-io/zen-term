import AppKit
import AppLog
import ControlProtocol
import ServerTestSupport
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class ControlWorktreeTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var configured: [Workspace] = []
    private let removals = WorktreeRemovalTracker()
    private var root: URL!
    private var repo: URL!

    private var startFolderName: String { PathDisplay.folderName(FileManager.default.temporaryDirectory) ?? "" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zt-control-worktree-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.appendingPathComponent("worktrees", isDirectory: true)
        repo = try GitFixture.makeRepo(at: root.appendingPathComponent("repo", isDirectory: true))
        git.repo(at: repo)
        try GitFixture.write("SECRET=1\n", to: repo.appendingPathComponent(".env"))
        configured = [entry]
        removals.onChanged = { [weak self] change in
            for c in self?.controllers ?? [] { c.worktreeRemovalsChanged(change) }
        }
    }

    override func tearDownWithError() throws {
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WorktreeStore.rootOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var entry: Workspace { Workspace(title: "Repo", path: repo, tabs: [], env: [:], carry: [".env"]) }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.worktreeRemovals = removals
        c.mountAndStart()
        controllers.append(c)
        return c
    }

    private var responder: ControlResponder {
        var responder = ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
        responder.loadWorkspaces = { [unowned self] completion in
            let entries = configured
            DispatchQueue.main.async { completion(entries) }
        }
        responder.worktreeRemovals = removals
        return responder
    }

    private func send(
        _ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), from pane: Int? = nil, in folder: URL? = nil
    ) throws -> ControlReply {
        var reply: ControlReply?
        let caller = pane.map { ControlCaller(pane: $0, cwd: folder?.path) }
        responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args, caller: caller)) { reply = $0 }
        waitUntil(reply != nil, "\(cmd.rawValue) to answer", timeout: 15)
        return try XCTUnwrap(reply)
    }

    private func result<P>(_ reply: ControlReply, as: P.Type) throws -> P {
        try XCTUnwrap(try reply.get() as? P, "\(reply)")
    }

    private struct AnsweredOK: Error {}

    private func error(_ reply: ControlReply) throws -> ControlError {
        guard case .failure(let error) = reply else {
            XCTFail("expected an error, got \(reply)")
            throw AnsweredOK()
        }
        return error
    }

    private func repoPane(in c: WindowController) throws -> Int {
        c.openWorkspaceForTesting(entry)
        return try XCTUnwrap(spawned.last?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func names(in c: WindowController) -> [String] { c.listing().workspaces.map(\.title) }

    private func openWorktree(_ branch: String, in c: WindowController) throws -> Worktree {
        let worktree = try WorktreeStore.create(branch: branch, in: repo, on: .thisMac)
        let opened = RepoPickerOverlay.workspace(for: worktree, parent: entry, repoRoot: repo)
        c.openWorkspaceForTesting(opened, origin: WorktreeOrigin(parent: entry, worktree: worktree))
        return worktree
    }

    func test_createMakesTheWorktreeWithItsCarry_opensNothing_andAnswersWithoutAWorkspace() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let before = names(in: c)
        let showing = c.activeWorkspaceIDForTesting

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(names(in: c), before)
        XCTAssertEqual(c.activeWorkspaceIDForTesting, showing)
        XCTAssertNil(made.window)
        XCTAssertNil(made.workspace)
        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
        XCTAssertTrue(GitFixture.exists(URL(fileURLWithPath: made.path).appendingPathComponent(".env")))
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac).map(\.path.path), [made.path])
        let wire = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
        XCTAssertEqual(Set(wire.keys), ["path", "carry"])
    }

    func test_createWithOpen_opensTheWorktreeUnderItsParentWithItsCarry_andLeavesTheView() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        c.openWorkspaceForTesting(Workspace(title: "Other", path: root, tabs: [], env: [:]))
        let showing = c.activeWorkspaceIDForTesting

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/x", open: true), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(names(in: c), [startFolderName, "Repo", "Repo: feat/x", "Other"])
        XCTAssertEqual(c.activeWorkspaceIDForTesting, showing)
        XCTAssertEqual(made.workspace?.title, "Repo: feat/x")
        XCTAssertEqual(made.workspace?.worktree, ListResult.Worktree(name: "feat/x", parent: repo.path))
        XCTAssertEqual(made.window, ControlAddress.window(c.windowID))
        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
        XCTAssertTrue(GitFixture.exists(URL(fileURLWithPath: made.path).appendingPathComponent(".env")))
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac).map(\.path.path), [made.path])
    }

    func test_createWithFocusOpensTheWorktreeAndSwitchesToIt() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)

        let made = try result(
            send(.worktreeCreate, ControlArgs(focus: true, branch: "feat/x"), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(made.workspace?.title, "Repo: feat/x")

        XCTAssertEqual(c.activeWorkspaceIDForTesting, c.workspaceIDsForTesting.last)
        XCTAssertEqual(c.workspaceNamesForTesting.last, "Repo: feat/x")
    }

    func test_createFromAWorktreesPaneMakesASiblingFromItsParentsEntry() throws {
        useRealGit()
        let c = makeWindow()
        _ = try openWorktree("feat/a", in: c)
        let caller = try XCTUnwrap(spawned.last?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/b", open: true), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(made.workspace?.worktree?.parent, repo.path)
    }

    func test_createStacksOnABranchAnotherWorktreeHas() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let lower = try WorktreeStore.create(branch: "feat/lower", in: repo, on: .thisMac)
        try GitFixture.write("lower\n", to: lower.path.appendingPathComponent("lower.txt"))
        try GitFixture.run(["add", "lower.txt"], in: lower.path)
        try GitFixture.run(["commit", "-qm", "on lower"], in: lower.path)

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/upper", base: "feat/lower"), from: caller),
            as: WorktreeResult.self)

        XCTAssertEqual(
            try GitFixture.run(["rev-parse", "HEAD"], in: URL(fileURLWithPath: made.path)),
            try GitFixture.run(["rev-parse", "feat/lower"], in: repo))
    }

    func test_createFromABaseThatIsNotThereFailsAndNamesIt() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)

        let failure = try error(send(.worktreeCreate, ControlArgs(branch: "feat/x", base: "ghost"), from: caller))

        XCTAssertEqual(failure.code, .failed)
        XCTAssertEqual(failure.message, "ghost is not a branch or commit in this repository.")
        XCTAssertEqual(try GitFixture.branches(in: repo), ["main"])
    }

    func test_anInvalidBranchFailsWithTheStoresMessage_andCreatesNothing() throws {
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let before = names(in: c)

        let failure = try error(send(.worktreeCreate, ControlArgs(branch: "feat..x"), from: caller))

        XCTAssertEqual(failure.code, .failed)
        XCTAssertEqual(failure.message, "feat..x is not a branch name git will take.")
        XCTAssertFalse(
            git.ran.contains {
                $0.argv.starts(with: ["git", "worktree", "add"]) || $0.argv.starts(with: ["git", "branch"])
            },
            "\(git.ran)")
        XCTAssertEqual(names(in: c), before)
    }

    func test_aWorkspaceWithNoEntryIsRefused_andTheEntryIsReadFresh() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        configured = []

        let refused = try error(send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertNil(refused.details)
        XCTAssertTrue(try WorktreeStore.list(in: repo, on: .thisMac).isEmpty)
    }

    private func startPane() throws -> Int {
        try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    func test_createFromAnUnconfiguredWorkspaceUsesTheEntryHoldingTheShellsFolder() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try startPane()
        let sub = repo.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller, in: sub), as: WorktreeResult.self)

        XCTAssertEqual(names(in: c), [startFolderName])
        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac).map(\.path.path), [made.path])
    }

    func test_createFromALinkedWorktreesFolderUsesItsReposEntry() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        let worktree = try WorktreeStore.create(branch: "feat/a", in: repo, on: .thisMac)

        _ = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/b"), from: caller, in: worktree.path),
            as: WorktreeResult.self)

        XCTAssertEqual(
            try WorktreeStore.list(in: repo, on: .thisMac).compactMap(\.branch).sorted(), ["feat/a", "feat/b"])
    }

    func test_anEntryAboveTheShellsRepoDoesNotClaimIt() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        configured = [Workspace(title: "Root", path: root, tabs: [], env: [:])]

        let refused = try error(send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller, in: repo))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertTrue(try WorktreeStore.list(in: repo, on: .thisMac).isEmpty)
    }

    private func otherRepo() throws -> (URL, Workspace) {
        let other = try GitFixture.makeRepo(at: root.appendingPathComponent("other", isDirectory: true))
        return (other, Workspace(title: "Other", path: other, tabs: [], env: [:], carry: []))
    }

    func test_workspaceArgumentWinsOverTheEntryHoldingTheShellsFolder() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        let (other, otherEntry) = try otherRepo()
        configured = [entry, otherEntry]

        let made = try result(
            send(.worktreeCreate, ControlArgs(workspace: other.path, branch: "feat/x"), from: caller, in: repo),
            as: WorktreeResult.self)

        XCTAssertEqual(try WorktreeStore.list(in: other, on: .thisMac).map(\.path.path), [made.path])
        XCTAssertTrue(try WorktreeStore.list(in: repo, on: .thisMac).isEmpty)
    }

    func test_removeByPathUsesThePathsRepoOverTheShellsFolder() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        let (other, otherEntry) = try otherRepo()
        configured = [entry, otherEntry]
        let worktree = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)

        _ = try result(
            send(.worktreeRemove, ControlArgs(path: worktree.path.path), from: caller, in: other), as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
    }

    func test_twoEntriesHoldingTheShellsFolderEquallyAreAmbiguous() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        configured = [entry, Workspace(title: "Twin", path: repo, tabs: [], env: [:])]

        let ambiguous = try error(send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller, in: repo))

        XCTAssertEqual(ambiguous.code, .ambiguous)
        XCTAssertTrue(try WorktreeStore.list(in: repo, on: .thisMac).isEmpty)
    }

    func test_aLinkedWorktreesSubfolderReachesTheEntryOnTheSameSubfolderOfTheRepo() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        let package = repo.appendingPathComponent("packages/app", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try GitFixture.write("app\n", to: package.appendingPathComponent("app.txt"))
        try GitFixture.run(["add", "."], in: repo)
        try GitFixture.run(["commit", "-m", "package"], in: repo)
        configured = [entry, Workspace(title: "App", path: package, tabs: [], env: [:], carry: [])]
        let worktree = try WorktreeStore.create(branch: "feat/a", in: repo, on: .thisMac)

        let made = try result(
            send(
                .worktreeCreate, ControlArgs(branch: "feat/b"), from: caller,
                in: worktree.path.appendingPathComponent("packages/app", isDirectory: true)),
            as: WorktreeResult.self)

        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [], skipped: []))
        XCTAssertEqual(
            try WorktreeStore.list(in: repo, on: .thisMac).compactMap(\.branch).sorted(), ["feat/a", "feat/b"])
    }

    private func repoInOtherCase() throws -> URL {
        let other = repo.deletingLastPathComponent().appendingPathComponent("REPO", isDirectory: true)
        try XCTSkipUnless(GitFixture.exists(other), "the temporary folder's volume is case-sensitive")
        return other
    }

    func test_createMatchesAConfiguredFolderWhateverItsCaseIsSpelled() throws {
        useRealGit()
        _ = makeWindow()
        let other = try repoInOtherCase()

        let made = try result(
            send(.worktreeCreate, ControlArgs(workspace: other.path, branch: "feat/x")), as: WorktreeResult.self)

        XCTAssertEqual(try WorktreeStore.list(in: repo, on: .thisMac).map(\.path.path), [made.path])
    }

    func test_createFromAPaneWhoseWorkspaceFolderIsSpelledInAnotherCaseUsesTheEntry() throws {
        useRealGit()
        let c = makeWindow()
        let other = try repoInOtherCase()
        c.openWorkspaceForTesting(Workspace(title: "Repo", path: other, tabs: [], env: [:], carry: []))
        let caller = try XCTUnwrap(spawned.last?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
    }

    func test_aShellFolderMatchesItsEntryWhateverEitherCaseIsSpelled() throws {
        useRealGit()
        _ = makeWindow()
        let caller = try startPane()
        let other = try repoInOtherCase()

        for (index, (entryFolder, shellFolder)) in [(repo!, other), (other, repo!)].enumerated() {
            configured = [Workspace(title: "Repo", path: entryFolder, tabs: [], env: [:], carry: [".env"])]
            let branch = "feat/\(index)"

            let made = try result(
                send(.worktreeCreate, ControlArgs(branch: branch), from: caller, in: shellFolder),
                as: WorktreeResult.self)

            XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
        }
    }

    func test_anOpenWorkspaceMatchesItsFolderWhateverItsCaseIsSpelled() throws {
        let c = makeWindow()
        let start = c.activeWorkspaceIDForTesting
        _ = try repoPane(in: c)
        let repoWorkspace = c.activeWorkspaceIDForTesting
        let other = try repoInOtherCase()
        c.activateWorkspace(start)

        _ = try result(send(.workspaceSwitch, ControlArgs(workspace: other.path)), as: NoPayload.self)

        XCTAssertEqual(c.activeWorkspaceIDForTesting, repoWorkspace)
    }

    func test_theEntrysSpellingReachesItsWorkspaceOpenUnderAnotherCase() throws {
        let c = makeWindow()
        let start = c.activeWorkspaceIDForTesting
        let other = try repoInOtherCase()
        c.openWorkspaceForTesting(Workspace(title: "Repo", path: other, tabs: [], env: [:], carry: []))
        let repoWorkspace = c.activeWorkspaceIDForTesting
        c.activateWorkspace(start)

        _ = try result(send(.workspaceSwitch, ControlArgs(workspace: repo.path)), as: NoPayload.self)

        XCTAssertEqual(c.activeWorkspaceIDForTesting, repoWorkspace)
    }

    func test_anExactFolderWinsOverASymlinkTwinInTheWorkspacesFile() throws {
        useRealGit()
        _ = makeWindow()
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        configured = [entry, Workspace(title: "Link", path: link, tabs: [], env: [:], carry: [])]

        for folder: URL in [repo, link] {
            let listed = try result(
                send(.worktreeList, ControlArgs(workspace: folder.path)), as: WorktreeListResult.self)

            XCTAssertEqual(listed.worktrees, [])
        }
    }

    func test_aConfiguredTitleThatIsNotOpenStillResolves() throws {
        useRealGit()
        _ = makeWindow()

        let listed = try result(send(.worktreeList, ControlArgs(workspace: "Repo")), as: WorktreeListResult.self)

        XCTAssertEqual(listed.worktrees, [])
    }

    func test_listReturnsTheReposWorktrees() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let worktree = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)

        let listed = try result(send(.worktreeList, from: caller), as: WorktreeListResult.self)

        XCTAssertEqual(
            listed.worktrees,
            [.init(path: worktree.path.path, branch: "feat/x", head: worktree.head, locked: false)])
    }

    func test_removeRefusesADirtyWorktreeAndListsItsFiles_thenForceRemovesItAndClosesItsTabs() throws {
        useRealGit()
        let c = makeWindow()
        let worktree = try openWorktree("feat/x", in: c)
        try GitFixture.write("draft\n", to: worktree.path.appendingPathComponent("notes.txt"))

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "Removing feat/x would lose 1 uncommitted file.")
        XCTAssertEqual(refused.details?.files, ["notes.txt"])
        XCTAssertEqual(refused.details?.lostCommits, 0)
        XCTAssertTrue(GitFixture.exists(worktree.path))
        XCTAssertTrue(names(in: c).contains("Repo: feat/x"))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
        XCTAssertFalse(names(in: c).contains("Repo: feat/x"))
        XCTAssertFalse(removals.isRemoving(worktree.path))
    }

    func test_removeRefusesACleanWorktreeWhoseTabIsRunning_andNamesWhatWouldStop_untilForced() throws {
        useRealGit()
        let c = makeWindow()
        let worktree = try openWorktree("feat/x", in: c)
        let busy = try XCTUnwrap(spawned.last)
        busy.isBusy = true
        busy.title = "npm run dev"

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "Removing feat/x would stop npm run dev.")
        XCTAssertEqual(refused.details?.panes.map(\.title), ["npm run dev"])
        XCTAssertEqual(refused.details?.files, [])
        XCTAssertTrue(GitFixture.exists(worktree.path))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
        XCTAssertFalse(names(in: c).contains("Repo: feat/x"))
    }

    func test_removeRefusesACleanIdleWorktreeThatIsAllItsWindowHolds_untilForced() throws {
        useRealGit()
        let c = makeWindow()
        let home = try XCTUnwrap(c.workspaceIDsForTesting.first)
        let worktree = try openWorktree("feat/x", in: c)
        for tab in c.tabIDsForTesting(workspace: home) { c.closeTabForTesting(tab: tab) }
        XCTAssertEqual(c.workspaceNamesForTesting, ["Repo: feat/x"])

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "Removing feat/x would close the window.")
        XCTAssertEqual(refused.details?.closesWindow, true)
        XCTAssertTrue(GitFixture.exists(worktree.path))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
    }

    func test_aRefusalWithSeveralReasonsReadsAsOneList() throws {
        useRealGit()
        let c = makeWindow()
        let home = try XCTUnwrap(c.workspaceIDsForTesting.first)
        let worktree = try openWorktree("feat/x", in: c)
        for tab in c.tabIDsForTesting(workspace: home) { c.closeTabForTesting(tab: tab) }
        let busy = try XCTUnwrap(spawned.last)
        busy.isBusy = true
        busy.title = "npm run dev"
        try GitFixture.write("draft\n", to: worktree.path.appendingPathComponent("notes.txt"))

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(
            refused.message, "Removing feat/x would close the window, stop npm run dev and lose 1 uncommitted file.")
    }

    func test_removeByPathTakesACleanWorktreeWithoutForce() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let worktree = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)

        _ = try result(send(.worktreeRemove, ControlArgs(path: worktree.path.path), from: caller), as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
    }

    func test_removeByFolderNameTakesTheWorktreeInThatFolder() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let worktree = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)

        _ = try result(send(.worktreeRemove, ControlArgs(branch: "feat-x"), from: caller), as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(worktree.path))
    }

    func test_removeByNamePrefersTheBranchOverAnotherWorktreesFolder() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let onBranch = try WorktreeStore.create(branch: "feat-y", in: repo, on: .thisMac)
        let inFolder = root.appendingPathComponent("elsewhere/feat-y", isDirectory: true)
        try GitFixture.run(["worktree", "add", "-q", "-b", "other", inFolder.path], in: repo)

        _ = try result(send(.worktreeRemove, ControlArgs(branch: "feat-y"), from: caller), as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(onBranch.path))
        XCTAssertTrue(GitFixture.exists(inFolder))
    }

    func test_removeByAFolderNameTwoWorktreesShareIsAmbiguous_andRemovesNothing() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let ours = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)
        let twin = root.appendingPathComponent("elsewhere/feat-x", isDirectory: true)
        try GitFixture.run(["worktree", "add", "-q", "-b", "other", twin.path], in: repo)

        let refused = try error(send(.worktreeRemove, ControlArgs(branch: "feat-x"), from: caller))

        XCTAssertEqual(refused.code, .ambiguous)
        XCTAssertTrue(refused.message.hasPrefix("feat-x names 2 worktrees: "), refused.message)
        XCTAssertTrue(GitFixture.exists(ours.path))
        XCTAssertTrue(GitFixture.exists(twin))
    }

    func test_removeRefusesALockedWorktreeEvenWithForce() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        let worktree = try WorktreeStore.create(branch: "feat/x", in: repo, on: .thisMac)
        try GitFixture.run(["worktree", "lock", worktree.path.path], in: repo)

        let refused = try error(
            send(.worktreeRemove, ControlArgs(force: true, branch: "feat/x"), from: caller))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "feat-x is locked. Unlock it before removing it.")
        XCTAssertTrue(GitFixture.exists(worktree.path))
    }

    func test_removeOfABranchWithNoWorktreeIsNotFound() throws {
        useRealGit()
        let c = makeWindow()
        let caller = try repoPane(in: c)

        let missing = try error(send(.worktreeRemove, ControlArgs(branch: "feat/none"), from: caller))

        XCTAssertEqual(missing.code, .notFound)
        XCTAssertTrue(
            missing.message.hasSuffix("has no worktree on a branch or in a folder named feat/none."), missing.message)
    }

    func test_removeEndsTheServerSessionItsBuildRan_andRemovesItsState() throws {
        useRealGit()
        try assertRemovalEndsTheSession(ofBuildAt: ".build/arm64-apple-macosx/debug/ZenTerm")
    }

    func test_removeEndsTheServerSessionOfABuildInSwiftPMsProductsLayout() throws {
        useRealGit()
        try assertRemovalEndsTheSession(ofBuildAt: ".build/out/Products/Debug/ZenTerm")
    }

    private func assertRemovalEndsTheSession(ofBuildAt layout: String) throws {
        let built = try buildWithServerSession(running: false, layout: layout)
        defer { built.end() }
        let state = ServerIdentity.stateFolder(
            of: built.session, environment: WorktreeServerSessions.environment)
        XCTAssertTrue(
            GitFixture.exists(state), "zen-server no longer keeps a session's state where worktree removal removes it")
        let log = try buildLog(built)
        XCTAssertFalse(built.root.serverProcesses().isEmpty, "the build's session never started")

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(built.worktree.path))
        XCTAssertEqual(built.root.serverProcesses(), [], "the build's session outlived its worktree")
        XCTAssertFalse(GitFixture.exists(state), "the build's session state outlived its worktree")
        XCTAssertFalse(GitFixture.exists(log), "the build's app log outlived its worktree")
    }

    func test_removeLeavesTheSessionOfABuildStillRunning() throws {
        useRealGit()
        try assertRemovalLeavesTheSession(ofRunningBuildAt: ".build/arm64-apple-macosx/debug/ZenTerm")
    }

    func test_removeLeavesTheSessionOfABuildStillRunningInSwiftPMsProductsLayout() throws {
        useRealGit()
        try assertRemovalLeavesTheSession(ofRunningBuildAt: ".build/out/Products/Debug/ZenTerm")
    }

    private func assertRemovalLeavesTheSession(ofRunningBuildAt layout: String) throws {
        let built = try buildWithServerSession(running: true, layout: layout)
        defer { built.end() }
        let state = ServerIdentity.stateFolder(
            of: built.session, environment: WorktreeServerSessions.environment)
        let log = try buildLog(built)
        defer { try? FileManager.default.removeItem(at: log) }

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertFalse(GitFixture.exists(built.worktree.path))
        XCTAssertFalse(built.root.serverProcesses().isEmpty, "removal stopped a running build's session")
        XCTAssertTrue(GitFixture.exists(state), "removal deleted a running build's session state")
        XCTAssertTrue(GitFixture.exists(log), "removal deleted a running build's app log")
    }

    // The build's own app log, which only that build writes, so the test may create and remove it.
    private func buildLog(_ built: BuiltWorktree) throws -> URL {
        let sink = LogFileSink.standard(flavor: WorktreeServerSessions.flavor(of: built.build))
        sink.writeLine("a line the build wrote")
        return try XCTUnwrap(sink.fileURLs.first)
    }

    private struct BuiltWorktree {
        let worktree: Worktree
        let build: URL
        let session: String
        let root: TestServerRoot
        let end: () -> Void
    }

    // A worktree with a debug build and its own server binary, whose build session runs under a test root.
    private func buildWithServerSession(running: Bool, layout: String) throws -> BuiltWorktree {
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
            "build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        let root = try TestServerRoot()
        WorktreeServerSessions.environmentOverrideForTesting = ProcessInfo.processInfo.environment
            .merging(root.endpoint.environment) { $1 }
        var program: Process?
        let end = {
            program?.terminate()
            WorktreeServerSessions.environmentOverrideForTesting = nil
            root.end()
        }
        do {
            let worktree = try openWorktree("feat/x", in: makeWindow())
            let build = worktree.path.appendingPathComponent(layout)
            try FileManager.default.createDirectory(
                at: build.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: build)
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--sign", "-", build.path]
            try sign.run()
            sign.waitUntilExit()
            XCTAssertEqual(sign.terminationStatus, 0)
            let binary = worktree.path.appendingPathComponent("Server/zenterm-server")
            try FileManager.default.createDirectory(
                at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: binary, withDestinationURL: TestServerRoot.executable)
            let name = try XCTUnwrap(WorktreeServerSessions.session(of: build.resolvingSymlinksInPath()))
            let start = Process()
            start.executableURL = binary
            start.arguments = ["server", "start"]
            start.environment = WorktreeServerSessions.environment.merging(["HC_SESSION": name]) { $1 }
            start.standardOutput = FileHandle.nullDevice
            try start.run()
            start.waitUntilExit()
            XCTAssertEqual(start.terminationStatus, 0)
            if running {
                let sleeper = Process()
                sleeper.executableURL = build
                sleeper.arguments = ["60"]
                try sleeper.run()
                program = sleeper
            }
            return BuiltWorktree(
                worktree: worktree, build: build.resolvingSymlinksInPath(), session: name, root: root, end: end)
        } catch {
            end()
            throw error
        }
    }
}
