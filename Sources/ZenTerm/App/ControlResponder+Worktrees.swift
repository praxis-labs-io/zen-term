import ControlProtocol
import Foundation

extension ControlResponder {
    func listWorktrees(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        withWorktreeEntry(request, reply: reply) { entry in
            DispatchQueue.global(qos: .userInitiated).async {
                let listed = Result { try WorktreeStore.list(in: entry.path, on: .thisMac, pruning: false) }
                DispatchQueue.main.async {
                    switch listed {
                    case .success(let worktrees):
                        reply(.success(WorktreeListResult(worktrees: worktrees.map(Self.listing))))
                    case .failure(let error):
                        reply(.failure(ControlError(.failed, error.localizedDescription)))
                    }
                }
            }
        }
    }

    func createWorktree(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let branch = request.args.branch, !branch.isEmpty else {
            return reply(.failure(ControlError(.badRequest, "worktree.create needs a branch.")))
        }
        let base: WorktreeStore.Base
        switch request.args.base {
        case nil, "default": base = .defaultBranch
        case "current": base = .currentCheckout
        case "": return reply(.failure(ControlError(.badRequest, "base is default, current, or a branch or commit.")))
        case let ref?: base = .ref(ref)
        }
        let made: NewWorktreeOverlay.Request =
            request.args.existing == true ? .existingBranch(branch) : .newBranch(branch, base)
        withWorktreeEntry(request, reply: reply) { entry in
            let target = RepoPickerOverlay.CreateTarget(workspace: entry, repo: entry.path)
            WorktreeCreation.start(made, from: target) { result in
                switch result {
                case .success(let created):
                    let opens = request.args.open == true || request.args.focus == true
                    reply(opens ? open(created, for: request) : .success(Self.made(created)))
                case .failure(let error): reply(.failure(ControlError(.failed, error.localizedDescription)))
                }
            }
        }
    }

    func removeWorktree(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        let target: WorktreeTarget
        switch (request.args.path, request.args.branch) {
        case (let path?, _) where path.hasPrefix("/"): target = .path(path)
        case (let path?, _): return reply(.failure(ControlError(.badRequest, "\(path) is not an absolute path.")))
        case (nil, let name?) where !name.isEmpty: target = .name(name)
        default: return reply(.failure(ControlError(.badRequest, "worktree.remove needs a worktree's path or branch.")))
        }
        let folder: URL? =
            if case .path(let path) = target { URL(fileURLWithPath: path, isDirectory: true) } else { nil }
        withWorktreeEntry(request, holding: folder, reply: reply) { entry in
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Self.find(target, in: entry)
                DispatchQueue.main.async {
                    switch found {
                    case .success(let (worktree, state)):
                        remove(
                            worktree, holding: state, from: entry.path, force: request.args.force == true, reply: reply)
                    case .failure(let error): reply(.failure(error))
                    }
                }
            }
        }
    }

    private func open(_ created: WorktreeCreation.Created, for request: ControlRequest) -> ControlReply {
        let path = created.origin.path.path
        guard
            let window = windows().first(where: { $0.holdsWorkspace(at: created.origin.parent.path) })
                ?? callerWindow(request)
        else { return .failure(ControlError(.failed, "The worktree is at \(path), but no window is open to show it.")) }
        let id = window.openConfiguredWorkspace(created.workspace, origin: created.origin)
        if request.args.focus == true {
            window.activateWorkspace(id)
            raise(window)
        }
        guard let listing = window.listing(of: id) else {
            return .failure(ControlError(.failed, "The worktree is at \(path), but its workspace closed."))
        }
        return .success(Self.made(created, window: ControlAddress.window(window.windowID), workspace: listing))
    }

    private static func made(
        _ created: WorktreeCreation.Created, window: String? = nil, workspace: ListResult.Workspace? = nil
    ) -> WorktreeResult {
        let carry = WorktreeResult.Carry(
            carried: created.carry.carried,
            skipped: created.carry.lost.map { WorktreeResult.Skipped(name: $0.name, reason: $0.reason.explanation) })
        return WorktreeResult(path: created.origin.path.path, carry: carry, window: window, workspace: workspace)
    }

    private func remove(
        _ worktree: Worktree, holding state: WorktreeState?, from repo: URL, force: Bool,
        reply: @escaping (ControlReply) -> Void
    ) {
        guard !worktreeRemovals.isRemoving(worktree.path) else {
            let removing = WorktreeStore.WorktreeError.alreadyRemoving(worktree.name).localizedDescription
            return reply(.failure(ControlError(.failed, removing)))
        }
        guard !worktree.isLocked else {
            let locked = WorktreeStore.WorktreeError.isLocked(worktree.path).localizedDescription
            return reply(.failure(ControlError(.refused, locked)))
        }
        if !force, let refusal = refusal(removing: worktree, holding: state) { return reply(.failure(refusal)) }
        worktreeRemovals.remove(worktree, in: repo) { error in
            reply(error.map { .failure(ControlError(.failed, $0.localizedDescription)) } ?? .success(NoPayload()))
        }
    }

    private func refusal(removing worktree: Worktree, holding state: WorktreeState?) -> ControlError? {
        let stakes = windows().map { $0.closeStakes(atPath: worktree.path) }
        let isRunning = stakes.contains(where: \.isRunning)
        let closesWindow = stakes.contains(where: \.closesWindow)
        guard !isRunning, !closesWindow, state?.isClean == true else {
            let details = ControlError.Details(
                panes: stakes.flatMap(\.panes), floats: stakes.flatMap(\.floats), closesWindow: closesWindow,
                files: state.map { $0.files.map(\.path) }, lostCommits: state?.lostCommits)
            let message = Self.refusalMessage(removing: worktree, holding: state, isRunning: isRunning, details)
            return ControlError(.refused, message, details: details)
        }
        return nil
    }

    private static func refusalMessage(
        removing worktree: Worktree, holding state: WorktreeState?, isRunning: Bool, _ details: ControlError.Details
    ) -> String {
        var consequences: [String] = []
        if details.closesWindow { consequences.append("close the window") }
        if isRunning { consequences.append(stopping(details.panes, details.floats)) }
        guard let state else {
            let unread = "Couldn't read \(worktree.name) to check for uncommitted files or commits."
            guard !consequences.isEmpty else { return unread }
            return "\(unread) Removing it would \(CloseWarning.list(consequences))."
        }
        let lost = [
            state.lostCommits > 0 ? WorktreeRemovalMessage.counted(state.lostCommits, "commit") : nil,
            state.files.isEmpty ? nil : WorktreeRemovalMessage.counted(state.files.count, "uncommitted file"),
        ].compactMap { $0 }
        if !lost.isEmpty { consequences.append("lose \(CloseWarning.list(lost))") }
        return "Removing \(worktree.name) would \(CloseWarning.list(consequences))."
    }

    private func withWorktreeEntry(
        _ request: ControlRequest, holding target: URL? = nil, reply: @escaping (ControlReply) -> Void,
        then body: @escaping (Workspace) -> Void
    ) {
        let address: String
        switch worktreeParent(request) {
        case .success(let found): address = found
        case .failure(let error): return reply(.failure(error))
        }
        let folder = request.args.workspace == nil ? target ?? callerShellFolder(request) : nil
        loadWorkspaces { entries in
            DispatchQueue.global(qos: .userInitiated).async {
                let holders = folder.map { Self.entries(holding: $0, among: entries) } ?? []
                DispatchQueue.main.async {
                    switch holders.count {
                    case 0:
                        respell(address, among: [entries.map(\.path)]) { address in
                            pick(address, from: entries, reply: reply, then: body)
                        }
                    case 1: body(holders[0])
                    default:
                        let path = folder?.path ?? address
                        reply(
                            .failure(ControlError(.ambiguous, "\(path) is in \(holders.count) configured workspaces.")))
                    }
                }
            }
        }
    }

    private func callerShellFolder(_ request: ControlRequest) -> URL? {
        if let cwd = request.caller?.cwd, cwd.hasPrefix("/") { return URL(fileURLWithPath: cwd, isDirectory: true) }
        return try? caller(request).get().pane?.cwd
    }

    // Matched as the same folder in the main checkout, so a linked worktree's folder reaches its repo's entries and an entry above the repo never claims it.
    private nonisolated static func entries(holding folder: URL, among entries: [Workspace]) -> [Workspace] {
        let held = resolvedFolder(folder)
        let checkouts = WorktreeStore.checkouts(of: folder, on: .thisMac).map(resolvedFolder)
        let repo = checkouts.first ?? held
        let anchor =
            checkouts.filter { isPath(held, inside: $0) }.max { $0.count < $1.count }
            .map { repo + held.dropFirst($0.count) } ?? repo
        let holders = entries.map { ($0, resolvedFolder($0.path)) }
            .filter { isPath($0.1, inside: repo) && isPath(anchor, inside: $0.1) }
        guard let deepest = holders.map(\.1.count).max() else { return [] }
        return holders.filter { $0.1.count == deepest }.map(\.0)
    }

    private nonisolated static func isPath(_ path: String, inside folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    private func pick(
        _ address: String, from entries: [Workspace], reply: @escaping (ControlReply) -> Void,
        then body: @escaping (Workspace) -> Void
    ) {
        let matches = entries.filter { Self.names($0, address) }
        switch (matches.count, ControlAddress.Workspace(address)) {
        case (1, _): body(matches[0])
        case (0, .folder(let path)):
            reply(
                .failure(
                    ControlError(
                        .refused,
                        "\(path) is not in the workspaces file. Worktrees are made from a configured workspace.")))
        case (0, _): reply(.failure(ControlError(.notFound, "No workspace is open or configured at \(address).")))
        default:
            reply(.failure(ControlError(.ambiguous, "\(address) names \(matches.count) configured workspaces.")))
        }
    }

    private func worktreeParent(_ request: ControlRequest) -> Result<String, ControlError> {
        let open: WorkspacePlace
        if let address = request.args.workspace {
            if case .host(let alias) = ControlAddress.Workspace(address) {
                guard GeneralConfig.current.sshHostAliases.contains(alias) else {
                    return .failure(ControlError(.notFound, "There is no remote host \(alias) in Settings."))
                }
                return .failure(Self.hostRefusal(address))
            }
            switch findOpenWorkspace(address) {
            case .success(let place): open = place
            case .failure(let error) where error.code == .notFound: return .success(address)
            case .failure(let error): return .failure(error)
            }
        } else {
            switch caller(request) {
            case .success(let context): open = WorkspacePlace(window: context.window, id: context.workspace)
            case .failure(let error): return .failure(error)
            }
        }
        if let host = open.window.host(of: open.id) {
            return .failure(Self.hostRefusal(ControlAddress.hostPrefix + host.alias))
        }
        guard let folder = open.window.worktreeParentFolder(of: open.id) else {
            return .failure(ControlError(.notFound, "That workspace is gone."))
        }
        return .success(folder.standardizedFileURL.path)
    }

    private static func hostRefusal(_ address: String) -> ControlError {
        ControlError(.refused, "\(address) is a remote host. Worktrees are made from a configured workspace.")
    }

    private nonisolated static func find(_ target: WorktreeTarget, in entry: Workspace)
        -> Result<(Worktree, WorktreeState?), ControlError>
    {
        let listed: [Worktree]
        do {
            listed = try WorktreeStore.list(in: entry.path, on: .thisMac, pruning: false)
        } catch {
            return .failure(ControlError(.failed, error.localizedDescription))
        }
        let matches: [Worktree]
        switch target {
        case .name(let name):
            let onBranch = listed.filter { $0.branch == name }
            matches = onBranch.isEmpty ? listed.filter { $0.path.lastPathComponent == name } : onBranch
        case .path(let path):
            let wanted = Self.resolvedFolder(URL(fileURLWithPath: path))
            matches = listed.filter { Self.resolvedFolder($0.path) == wanted }
        }
        guard matches.count < 2 else {
            let folders = matches.map(\.path.path).joined(separator: ", ")
            return .failure(ControlError(.ambiguous, "\(target.text) names \(matches.count) worktrees: \(folders)."))
        }
        guard let worktree = matches.first else {
            return .failure(ControlError(.notFound, "\(entry.title) has no worktree \(target.missing)."))
        }
        return .success((worktree, WorktreeStore.state(at: worktree.path, on: .thisMac, countingLostCommits: true)))
    }

    private static func listing(_ worktree: Worktree) -> WorktreeListResult.Worktree {
        WorktreeListResult.Worktree(
            path: worktree.path.path, branch: worktree.branch, head: worktree.head, locked: worktree.isLocked)
    }

    nonisolated enum WorktreeTarget {
        case path(String)
        case name(String)

        var text: String {
            switch self {
            case .path(let text), .name(let text): return text
            }
        }

        var missing: String {
            switch self {
            case .path(let path): return "at \(path)"
            case .name(let name): return "on a branch or in a folder named \(name)"
            }
        }
    }
}
