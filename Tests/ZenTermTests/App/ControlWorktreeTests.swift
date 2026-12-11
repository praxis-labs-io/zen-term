import AppKit
import ControlProtocol
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// The app verbs zen uses to show a made worktree and close a removed one's tabs, in a window.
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
        removals.onChanged = { [unowned self] change in
            for window in controllers { window.worktreeRemovalsChanged(change) }
        }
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

    private func names(in c: WindowController) -> [String] { c.listing().workspaces.map(\.title) }

    // A worktree git lists for the repo, opened as its workspace under the repo's entry.
    private func openWorktree(in c: WindowController) throws -> Worktree {
        let path = root.appendingPathComponent("worktrees/feat-x", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let worktree = Worktree(path: path, branch: "feat/x", head: featHead, isLocked: false)
        let listing = WorktreePorcelain.listing([
            WorktreePorcelain.record(repo, head: mainHead, branch: "main"),
            WorktreePorcelain.record(path, head: featHead, branch: "feat/x"),
        ])
        for folder in [repo!, path] {
            git.reply(WorktreePorcelain.argv, listing, in: folder)
        }
        let opened = RepoPickerOverlay.workspace(for: worktree, parent: entry, repoRoot: repo)
        c.openWorkspaceForTesting(opened, origin: WorktreeOrigin(parent: entry, worktree: worktree))
        return worktree
    }

    // A worktree git lists for the repo that no window shows yet.
    private func listedWorktree() throws -> Worktree {
        let path = root.appendingPathComponent("worktrees/feat-x", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        git.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([
                WorktreePorcelain.record(repo, head: mainHead, branch: "main"),
                WorktreePorcelain.record(path, head: featHead, branch: "feat/x"),
            ]), in: repo)
        return Worktree(path: path, branch: "feat/x", head: featHead, isLocked: false)
    }

    func test_openOpensTheWorktreeUnderItsParent_andLeavesTheView() throws {
        let c = makeWindow()
        _ = try repoPane(in: c)
        c.openWorkspaceForTesting(Workspace(title: "Other", path: root, tabs: [], env: [:]))
        let showing = c.activeWorkspaceIDForTesting
        let worktree = try listedWorktree()

        let shown = try result(
            send(.worktreeOpen, ControlArgs(workspace: repo.path, path: worktree.path.path)), as: WorkspaceResult.self)

        XCTAssertEqual(names(in: c), [startFolderName, "Repo", "Repo: feat/x", "Other"])
        XCTAssertEqual(c.activeWorkspaceIDForTesting, showing)
        XCTAssertEqual(shown.workspace.title, "Repo: feat/x")
        XCTAssertEqual(shown.workspace.worktree, ListResult.Worktree(name: "feat/x", parent: repo.path))
        XCTAssertEqual(shown.window, ControlAddress.window(c.windowID))
    }

    func test_openWithFocusSwitchesToTheWorktree() throws {
        let c = makeWindow()
        _ = try repoPane(in: c)
        let worktree = try listedWorktree()

        _ = try result(
            send(.worktreeOpen, ControlArgs(workspace: repo.path, path: worktree.path.path, focus: true)),
            as: WorkspaceResult.self)

        XCTAssertEqual(c.activeWorkspaceIDForTesting, c.workspaceIDsForTesting.last)
        XCTAssertEqual(c.workspaceNamesForTesting.last, "Repo: feat/x")
    }

    func test_openOfAFolderGitDoesNotListIsNotFound() throws {
        _ = makeWindow()
        _ = try listedWorktree()

        let missing = try error(send(.worktreeOpen, ControlArgs(workspace: repo.path, path: "/elsewhere/feat-y")))

        XCTAssertEqual(missing.code, .notFound)
        XCTAssertEqual(missing.message, "Repo has no worktree at /elsewhere/feat-y.")
    }

    private func repoInOtherCase() throws -> URL {
        let other = repo.deletingLastPathComponent().appendingPathComponent("REPO", isDirectory: true)
        try XCTSkipUnless(TemporaryVolume.isCaseInsensitive, "the temporary folder's volume is case-sensitive")
        return other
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

    func test_closeClosesTheWorktreesWorkspace() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)
        XCTAssertTrue(names(in: c).contains("Repo: feat/x"))

        _ = try result(send(.worktreeClose, ControlArgs(path: worktree.path.path)), as: NoPayload.self)

        XCTAssertFalse(names(in: c).contains("Repo: feat/x"))
    }

    func test_aDryRunOverARunningTab_namesWhatWouldStop_andClosesNothing() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)
        let busy = try XCTUnwrap(spawned.last)
        busy.isBusy = true
        busy.title = "npm run dev"

        let refused = try error(send(.worktreeClose, ControlArgs(path: worktree.path.path, dryRun: true)))

        XCTAssertEqual(refused.code, .refused)
        XCTAssertEqual(refused.details?.panes.map(\.title), ["npm run dev"])
        XCTAssertEqual(refused.details?.closesWindow, false)
        XCTAssertTrue(names(in: c).contains("Repo: feat/x"))
    }

    func test_aDryRunOverTheWindowsLastWorkspace_saysItClosesTheWindow() throws {
        let c = makeWindow()
        let home = try XCTUnwrap(c.workspaceIDsForTesting.first)
        let worktree = try openWorktree(in: c)
        for tab in c.tabIDsForTesting(workspace: home) { c.closeTabForTesting(tab: tab) }
        XCTAssertEqual(c.workspaceNamesForTesting, ["Repo: feat/x"])

        let refused = try error(send(.worktreeClose, ControlArgs(path: worktree.path.path, dryRun: true)))

        XCTAssertEqual(refused.details?.closesWindow, true)
        XCTAssertEqual(c.workspaceNamesForTesting, ["Repo: feat/x"])
    }

    func test_aDryRunOverAnIdleTab_closesNothing_andRefusesNothing() throws {
        let c = makeWindow()
        let worktree = try openWorktree(in: c)

        _ = try result(send(.worktreeClose, ControlArgs(path: worktree.path.path, dryRun: true)), as: NoPayload.self)

        XCTAssertTrue(names(in: c).contains("Repo: feat/x"))
    }
}
