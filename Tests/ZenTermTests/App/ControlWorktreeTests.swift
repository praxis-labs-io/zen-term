import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// The worktree commands from a pane in a window; ControlWorktreeCommandTests holds the rest with no window.
final class ControlWorktreeTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var configured: [Workspace] = []
    private let removals = WorktreeRemovalTracker()
    private var root: URL!
    private var repo: URL!
    private let mainHead = "1111111111111111111111111111111111111111"
    private let featHead = "2222222222222222222222222222222222222222"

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
        repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.appendingPathComponent("worktrees", isDirectory: true)
        git.repo(at: repo)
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
        return try lastPane()
    }

    private func lastPane() throws -> Int {
        try XCTUnwrap(spawned.last?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func startPane() throws -> Int {
        try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func names(in c: WindowController) -> [String] { c.listing().workspaces.map(\.title) }

    private func makeRealRepo() throws {
        useRealGit()
        try FileManager.default.removeItem(at: repo)
        _ = try GitFixture.makeRepo(at: repo)
        try GitFixture.write("SECRET=1\n", to: repo.appendingPathComponent(".env"))
    }

    // A worktree git lists for the repo, with a clean status, opened as its workspace under the repo's entry.
    private func openWorktree(in c: WindowController) throws -> Worktree {
        let path = root.appendingPathComponent("worktrees/feat-x", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let worktree = Worktree(path: path, branch: "feat/x", head: featHead, isLocked: false)
        let listing = [
            ["worktree \(repo.path)", "HEAD \(mainHead)", "branch refs/heads/main"],
            ["worktree \(path.path)", "HEAD \(featHead)", "branch refs/heads/feat/x"],
        ].map { $0.map { $0 + "\0" }.joined() + "\0" }.joined()
        for folder in [repo!, path] {
            git.reply(["git", "worktree", "list", "--porcelain", "-z"], listing, in: folder)
        }
        status(of: path)
        git.reply(["git", "worktree", "remove", "--force", path.path], in: repo)
        let opened = RepoPickerOverlay.workspace(for: worktree, parent: entry, repoRoot: repo)
        c.openWorkspaceForTesting(opened, origin: WorktreeOrigin(parent: entry, worktree: worktree))
        return worktree
    }

    private func status(of checkout: URL, _ lines: String...) {
        git.reply(
            ["git", "status", "--porcelain=v2", "--untracked-files=all", "-z"], lines.map { $0 + "\0" }.joined(),
            in: checkout)
        git.reply(["git", "rev-list", "--count", "HEAD", "--not", "--glob=refs/*", mainHead], "0", in: checkout)
    }

    private func noWorktrees(answeringIn folders: URL...) {
        for folder in folders {
            git.reply(
                ["git", "worktree", "list", "--porcelain", "-z"],
                "worktree \(repo.path)\0HEAD \(mainHead)\0branch refs/heads/main\0\0", in: folder)
        }
    }

    private func ranRemove(of path: URL) -> Bool {
        git.ran.contains { $0.argv == ["git", "worktree", "remove", "--force", path.path] }
    }

    func test_createOpensNothing_andWithOpenOpensTheWorktreeUnderItsParentWithItsCarry_andLeavesTheView() throws {
        try makeRealRepo()
        let c = makeWindow()
        let caller = try repoPane(in: c)
        c.openWorkspaceForTesting(Workspace(title: "Other", path: root, tabs: [], env: [:]))
        let showing = c.activeWorkspaceIDForTesting

        let closed = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/closed"), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(names(in: c), [startFolderName, "Repo", "Other"])
        XCTAssertNil(closed.workspace)
        XCTAssertTrue(GitFixture.exists(URL(fileURLWithPath: closed.path).appendingPathComponent(".env")))

        let made = try result(
            send(.worktreeCreate, ControlArgs(branch: "feat/x", open: true), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(names(in: c), [startFolderName, "Repo", "Repo: feat/x", "Other"])
        XCTAssertEqual(c.activeWorkspaceIDForTesting, showing)
        XCTAssertEqual(made.workspace?.title, "Repo: feat/x")
        XCTAssertEqual(made.workspace?.worktree, ListResult.Worktree(name: "feat/x", parent: repo.path))
        XCTAssertEqual(made.window, ControlAddress.window(c.windowID))
        XCTAssertEqual(made.carry, WorktreeResult.Carry(carried: [".env"], skipped: []))
        XCTAssertTrue(GitFixture.exists(URL(fileURLWithPath: made.path).appendingPathComponent(".env")))
        XCTAssertEqual(Set(try WorktreeStore.list(in: repo, on: .thisMac).map(\.path.path)), [closed.path, made.path])
    }

    func test_createWithFocusOpensTheWorktreeAndSwitchesToIt() throws {
        try makeRealRepo()
        let c = makeWindow()
        let caller = try repoPane(in: c)

        let made = try result(
            send(.worktreeCreate, ControlArgs(focus: true, branch: "feat/x"), from: caller), as: WorktreeResult.self)

        XCTAssertEqual(made.workspace?.title, "Repo: feat/x")

        XCTAssertEqual(c.activeWorkspaceIDForTesting, c.workspaceIDsForTesting.last)
        XCTAssertEqual(c.workspaceNamesForTesting.last, "Repo: feat/x")
    }

    func test_aWorktreesPaneReachesItsParentsEntry() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)

        let listed = try result(send(.worktreeList, from: try lastPane()), as: WorktreeListResult.self)

        XCTAssertEqual(listed.worktrees.map(\.path), [worktree.path.path])
    }

    func test_anUnconfiguredWorkspacesPaneReachesTheEntryHoldingItsShellsFolder() throws {
        let c = makeWindow()
        let sub = repo.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        noWorktrees(answeringIn: repo, sub)

        let listed = try result(send(.worktreeList, from: try startPane(), in: sub), as: WorktreeListResult.self)

        XCTAssertEqual(listed.worktrees, [])
        XCTAssertEqual(names(in: c), [startFolderName])
    }

    func test_twoEntriesHoldingTheShellsFolderEquallyAreAmbiguous() throws {
        _ = makeWindow()
        configured = [entry, Workspace(title: "Twin", path: repo, tabs: [], env: [:])]
        noWorktrees(answeringIn: repo)

        let ambiguous = try error(send(.worktreeCreate, ControlArgs(branch: "feat/x"), from: try startPane(), in: repo))

        XCTAssertEqual(ambiguous.code, .ambiguous)
        XCTAssertEqual(ambiguous.message, "\(repo.path) is in 2 configured workspaces.")
    }

    func test_removeByPathUsesThePathsRepoOverTheShellsFolder() throws {
        let c = makeWindow()
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        git.repo(at: other)
        noWorktrees(answeringIn: other)
        configured = [entry, Workspace(title: "Other", path: other, tabs: [], env: [:], carry: [])]
        let worktree = try openWorktree(in: c)

        _ = try result(
            send(.worktreeRemove, ControlArgs(path: worktree.path.path), from: try startPane(), in: other),
            as: NoPayload.self)

        XCTAssertTrue(ranRemove(of: worktree.path))
    }

    private func repoInOtherCase() throws -> URL {
        let other = repo.deletingLastPathComponent().appendingPathComponent("REPO", isDirectory: true)
        try XCTSkipUnless(TemporaryVolume.isCaseInsensitive, "the temporary folder's volume is case-sensitive")
        return other
    }

    func test_aPaneWhoseWorkspaceFolderIsSpelledInAnotherCaseReachesTheEntry() throws {
        let c = makeWindow()
        let other = try repoInOtherCase()
        c.openWorkspaceForTesting(Workspace(title: "Repo", path: other, tabs: [], env: [:], carry: []))
        noWorktrees(answeringIn: repo, other)

        let listed = try result(send(.worktreeList, from: try lastPane()), as: WorktreeListResult.self)

        XCTAssertEqual(listed.worktrees, [])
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

    func test_aForcedRemovalClosesTheWorktreesWorkspace() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)
        status(of: worktree.path, "? notes.txt")
        XCTAssertTrue(names(in: c).contains("Repo: feat/x"))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertTrue(ranRemove(of: worktree.path))
        XCTAssertFalse(names(in: c).contains("Repo: feat/x"))
        XCTAssertFalse(removals.isRemoving(worktree.path))
    }

    func test_removeRefusesACleanWorktreeWhoseTabIsRunning_andNamesWhatWouldStop_untilForced() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)
        let busy = try XCTUnwrap(spawned.last)
        busy.isBusy = true
        busy.title = "npm run dev"

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "Removing feat/x would stop npm run dev.")
        XCTAssertEqual(refused.details?.panes.map(\.title), ["npm run dev"])
        XCTAssertEqual(refused.details?.files, [])
        XCTAssertFalse(ranRemove(of: worktree.path))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertTrue(ranRemove(of: worktree.path))
        XCTAssertFalse(names(in: c).contains("Repo: feat/x"))
    }

    func test_removeRefusesACleanIdleWorktreeThatIsAllItsWindowHolds_untilForced() throws {
        let c = makeWindow()
        let home = try XCTUnwrap(c.workspaceIDsForTesting.first)
        let worktree = try openWorktree(in: c)
        for tab in c.tabIDsForTesting(workspace: home) { c.closeTabForTesting(tab: tab) }
        XCTAssertEqual(c.workspaceNamesForTesting, ["Repo: feat/x"])

        let refused = try error(send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.message, "Removing feat/x would close the window.")
        XCTAssertEqual(refused.details?.closesWindow, true)
        XCTAssertFalse(ranRemove(of: worktree.path))

        _ = try result(
            send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")),
            as: NoPayload.self)

        XCTAssertTrue(ranRemove(of: worktree.path))
    }
}
