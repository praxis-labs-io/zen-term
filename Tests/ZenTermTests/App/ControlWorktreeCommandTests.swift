import ControlProtocol
import Foundation
import Testing

@testable import ZenTerm

// The worktree commands with no window open, on canned git: a configured workspace named by the workspace argument.
@MainActor
@Suite(.serialized)
final class ControlWorktreeCommandTests {
    private let git = FakeRunner.install()
    private let root: URL
    private let repo: URL
    private var configured: [Workspace] = []
    private let mainHead = "1111111111111111111111111111111111111111"
    private let featHead = "2222222222222222222222222222222222222222"

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zt-control-worktree-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git.repo(at: repo)
        configured = [entry]
    }

    deinit {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
    }

    private var entry: Workspace { Workspace(title: "Repo", path: repo, tabs: [], env: [:], carry: [".env"]) }

    private var responder: ControlResponder {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        responder.loadWorkspaces = { [unowned self] completion in
            let entries = configured
            DispatchQueue.main.async { completion(entries) }
        }
        return responder
    }

    private func send(_ cmd: ControlCommand, _ args: ControlArgs, caller: ControlCaller? = nil) async -> ControlReply {
        let responder = responder
        return await withCheckedContinuation { answered in
            responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args, caller: caller)) {
                answered.resume(returning: $0)
            }
        }
    }

    private struct AnsweredOK: Error {}

    private func error(_ reply: ControlReply, sourceLocation: SourceLocation = #_sourceLocation) throws -> ControlError
    {
        guard case .failure(let error) = reply else {
            Issue.record("expected an error, got \(reply)", sourceLocation: sourceLocation)
            throw AnsweredOK()
        }
        return error
    }

    private func listed(_ reply: ControlReply) throws -> [WorktreeListResult.Worktree] {
        try #require(try reply.get() as? WorktreeListResult, "\(reply)").worktrees
    }

    private func folder(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func record(_ path: URL, head: String, branch: String?, locked: Bool = false) -> [String] {
        ["worktree \(path.path)", "HEAD \(head)", branch.map { "branch refs/heads/\($0)" } ?? "detached"]
            + (locked ? ["locked"] : [])
    }

    private func listing(_ worktrees: [[String]]) -> String {
        worktrees.map { $0.map { $0 + "\0" }.joined() + "\0" }.joined()
    }

    // The listing every checkout of the repo answers, with the repo's main checkout first as git writes it.
    private func worktrees(_ linked: [[String]], answeringIn extra: [URL] = []) {
        let records = [record(repo, head: mainHead, branch: "main")] + linked
        let answer = listing(records)
        let checkouts = records.compactMap { $0.first.map { URL(fileURLWithPath: String($0.dropFirst(9))) } }
        for folder in checkouts + extra {
            git.reply(["git", "worktree", "list", "--porcelain", "-z"], answer, in: folder)
        }
    }

    private func status(of checkout: URL, _ lines: String..., heads: [String]) {
        git.reply(
            ["git", "status", "--porcelain=v2", "--untracked-files=all", "-z"],
            lines.map { $0 + "\0" }.joined(), in: checkout)
        git.reply(["git", "rev-list", "--count", "HEAD", "--not", "--glob=refs/*"] + heads, "0", in: checkout)
    }

    private func removes(_ worktree: URL) {
        git.reply(["git", "worktree", "remove", "--force", worktree.path], in: repo)
    }

    private func ranRemove(of worktree: URL) -> Bool {
        git.ran.contains { $0.argv == ["git", "worktree", "remove", "--force", worktree.path] }
    }

    @Test func anInvalidBranchFailsWithTheStoresMessage_andCreatesNothing() async throws {
        let failure = try error(await send(.worktreeCreate, ControlArgs(workspace: repo.path, branch: "feat..x")))

        #expect(failure.code == .failed)
        #expect(failure.message == "feat..x is not a branch name git will take.")
        #expect(
            !git.ran.contains {
                $0.argv.starts(with: ["git", "worktree", "add"]) || $0.argv.starts(with: ["git", "branch"])
            })
    }

    @Test func createFromABaseThatIsNotThereFailsAndNamesIt() async throws {
        git.reply(["git", "check-ref-format", "refs/heads/feat/x"])

        let failure = try error(
            await send(.worktreeCreate, ControlArgs(workspace: repo.path, branch: "feat/x", base: "ghost")))

        #expect(failure.code == .failed)
        #expect(failure.message == "ghost is not a branch or commit in this repository.")
        #expect(!git.ran.contains { $0.argv.starts(with: ["git", "branch"]) })
    }

    @Test func aFolderMissingFromTheWorkspacesFileIsRefused_andTheFileIsReadFresh() async throws {
        worktrees([])
        _ = try listed(await send(.worktreeList, ControlArgs(workspace: repo.path)))
        configured = []

        let refused = try error(await send(.worktreeList, ControlArgs(workspace: repo.path)))

        #expect(refused.code == .refused)
        #expect(
            refused.message
                == "\(repo.path) is not in the workspaces file. Worktrees are made from a configured workspace.")
        #expect(refused.details == nil)
    }

    @Test func listReturnsTheReposWorktrees() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([
            record(feat, head: featHead, branch: "feat/x"),
            record(try folder("worktrees/held"), head: featHead, branch: nil, locked: true),
        ])

        let found = try listed(await send(.worktreeList, ControlArgs(workspace: repo.path)))

        #expect(
            found == [
                .init(path: feat.path, branch: "feat/x", head: featHead, locked: false),
                .init(
                    path: root.appendingPathComponent("worktrees/held").path, branch: nil, head: featHead, locked: true),
            ])
    }

    @Test func aConfiguredTitleThatIsNotOpenStillResolves() async throws {
        worktrees([])

        let found = try listed(await send(.worktreeList, ControlArgs(workspace: "Repo")))

        #expect(found == [])
    }

    @Test func theWorkspaceArgumentWinsOverTheCallersShellFolder() async throws {
        let other = try folder("other")
        git.repo(at: other)
        configured = [entry, Workspace(title: "Other", path: other, tabs: [], env: [:])]
        worktrees([])
        let elsewhere = try folder("worktrees/other-x")
        git.reply(
            ["git", "worktree", "list", "--porcelain", "-z"],
            listing([
                record(other, head: mainHead, branch: "main"), record(elsewhere, head: featHead, branch: "feat/x"),
            ]),
            in: other)

        let found = try listed(
            await send(
                .worktreeList, ControlArgs(workspace: other.path), caller: ControlCaller(pane: 999, cwd: repo.path)))

        #expect(found.map(\.path) == [elsewhere.path])
    }

    @Test func anExactFolderWinsOverASymlinkTwinInTheWorkspacesFile() async throws {
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        configured = [entry, Workspace(title: "Link", path: link, tabs: [], env: [:], carry: [])]
        git.repo(at: link)
        worktrees([], answeringIn: [link])

        for folder in [repo, link] {
            #expect(try listed(await send(.worktreeList, ControlArgs(workspace: folder.path))) == [])
        }
    }

    @Test(.enabled(if: caseInsensitive, "the temporary folder's volume is case-sensitive"))
    func aConfiguredFolderMatchesWhateverItsCaseIsSpelled() async throws {
        worktrees([])

        let found = try listed(
            await send(.worktreeList, ControlArgs(workspace: root.appendingPathComponent("REPO").path)))

        #expect(found == [])
    }

    @Test func removeByPathTakesACleanWorktreeWithoutForce() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([record(feat, head: featHead, branch: "feat/x")])
        status(of: feat, heads: [mainHead])
        removes(feat)

        let reply = await send(.worktreeRemove, ControlArgs(workspace: repo.path, path: feat.path))

        #expect(try reply.get() is NoPayload, "\(reply)")
        #expect(ranRemove(of: feat))
    }

    @Test func removeByFolderNameTakesTheWorktreeInThatFolder() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([record(feat, head: featHead, branch: "feat/x")])
        status(of: feat, heads: [mainHead])
        removes(feat)

        let reply = await send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat-x"))

        #expect(try reply.get() is NoPayload, "\(reply)")
        #expect(ranRemove(of: feat))
    }

    @Test func removeByNamePrefersTheBranchOverAnotherWorktreesFolder() async throws {
        let onBranch = try folder("worktrees/feat-y")
        let inFolder = try folder("elsewhere/feat-y")
        worktrees([
            record(onBranch, head: featHead, branch: "feat-y"), record(inFolder, head: featHead, branch: "other"),
        ])
        status(of: onBranch, heads: [mainHead, featHead])
        removes(onBranch)

        let reply = await send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat-y"))

        #expect(try reply.get() is NoPayload, "\(reply)")
        #expect(ranRemove(of: onBranch))
        #expect(!ranRemove(of: inFolder))
    }

    @Test func removeByAFolderNameTwoWorktreesShareIsAmbiguous_andRemovesNothing() async throws {
        let ours = try folder("worktrees/feat-x")
        let twin = try folder("elsewhere/feat-x")
        worktrees([record(ours, head: featHead, branch: "feat/x"), record(twin, head: featHead, branch: "other")])

        let refused = try error(await send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat-x")))

        #expect(refused.code == .ambiguous)
        #expect(refused.message == "feat-x names 2 worktrees: \(ours.path), \(twin.path).")
        #expect(!git.ran.contains { $0.argv.starts(with: ["git", "worktree", "remove"]) })
    }

    @Test func removeRefusesALockedWorktreeEvenWithForce() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([record(feat, head: featHead, branch: "feat/x", locked: true)])
        status(of: feat, heads: [mainHead])

        let refused = try error(
            await send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x")))

        #expect(refused.code == .refused)
        #expect(refused.message == "feat-x is locked. Unlock it before removing it.")
        #expect(!ranRemove(of: feat))
    }

    @Test func removeOfABranchWithNoWorktreeIsNotFound() async throws {
        worktrees([])

        let missing = try error(await send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/none")))

        #expect(missing.code == .notFound)
        #expect(missing.message == "Repo has no worktree on a branch or in a folder named feat/none.")
    }

    @Test func removeRefusesADirtyWorktreeAndListsItsFiles_untilForced() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([record(feat, head: featHead, branch: "feat/x")])
        status(of: feat, "? notes.txt", heads: [mainHead])
        removes(feat)

        let refused = try error(await send(.worktreeRemove, ControlArgs(workspace: repo.path, branch: "feat/x")))

        #expect(refused.code == .refused)
        #expect(refused.message == "Removing feat/x would lose 1 uncommitted file.")
        #expect(refused.details?.files == ["notes.txt"])
        #expect(refused.details?.lostCommits == 0)
        #expect(!ranRemove(of: feat))

        let forced = await send(.worktreeRemove, ControlArgs(workspace: repo.path, force: true, branch: "feat/x"))

        #expect(try forced.get() is NoPayload, "\(forced)")
        #expect(ranRemove(of: feat))
    }

    @Test func aRefusalWithSeveralReasonsReadsAsOneList() {
        let worktree = Worktree(path: repo, branch: "feat/x", head: featHead, isLocked: false)
        let state = WorktreeState(files: [WorktreeFileChange(path: "notes.txt", categories: [])], lostCommits: 2)
        let details = ControlError.Details(
            panes: [], floats: [], closesWindow: true, files: ["notes.txt"], lostCommits: 2)

        let message = ControlResponder.refusalMessage(removing: worktree, holding: state, isRunning: false, details)

        #expect(message == "Removing feat/x would close the window and lose 2 commits and 1 uncommitted file.")
    }

    @Test func aCreatedWorktreeLeftClosedAnswersItsPathAndCarryAlone() throws {
        let worktree = Worktree(path: try folder("worktrees/feat-x"), branch: "feat/x", head: featHead, isLocked: false)
        let carry = CarryReport(
            carried: [".env"],
            skipped: [.init(name: ".npmrc", reason: .tracked), .init(name: ".tool-versions", reason: .notThere)])
        let created = WorktreeCreation.Created(
            workspace: entry, origin: WorktreeOrigin(parent: entry, worktree: worktree), carry: carry)

        let made = ControlResponder.made(created)

        #expect(made.path == worktree.path.path)
        #expect(
            made.carry
                == WorktreeResult.Carry(
                    carried: [".env"], skipped: [.init(name: ".npmrc", reason: "is tracked by git")]))
        let wire = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
        #expect(Set(wire.keys) == ["path", "carry"])
    }

    nonisolated static let caseInsensitive: Bool = {
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("zt-case-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        return FileManager.default.fileExists(atPath: probe.path.uppercased())
    }()
}
