import ControlProtocol
import Foundation
import ServerKit
import WorktreeKit

// The configured workspace a worktree verb works from: an entry of the workspaces file on the machine zen runs on,
// found as the app found it. An address names an open workspace first; with no layout to read, an entry.
struct WorktreeParent {
    let entries: [Workspace]
    let layout: () async throws(ZenFailure) -> ServerLayout

    static func reading(
        through server: MachineServer,
        configFolder: URL = ConfigFolder.url(
            environment: ProcessInfo.processInfo.environment, home: FileManager.default.homeDirectoryForCurrentUser)
    ) -> WorktreeParent {
        WorktreeParent(
            entries: WorkspacesParser.load(from: configFolder),
            layout: { () async throws(ZenFailure) -> ServerLayout in
                try await server.call { connection in try await ServerLayout.read(connection, caller: server.caller) }
            })
    }

    // With no address, the entry holding `folder`, else the one the caller's workspace was made from.
    func entry(_ address: String?, holding folder: URL) async throws(ZenFailure) -> Workspace {
        guard let address else {
            let holders = try await WorktreeGit.run { Workspace.holders(of: folder, among: entries) }
            switch holders.count {
            case 0: return try pick(try parentFolder(of: try await layout().workspace(nil)))
            case 1: return holders[0]
            default:
                throw ServerLayout.failure(
                    .ambiguous, "\(folder.path) is in \(holders.count) configured workspaces.")
            }
        }
        let open: [ServerLayout.Place]
        do {
            open = try await layout().workspaces(named: address)
        } catch {
            return try pick(address)
        }
        switch open.count {
        case 0: return try pick(address)
        case 1:
            let folder = try parentFolder(of: open[0])
            if let named = try? pick(address), sameFolder(folder, named) { return named }
            return try pick(folder)
        default: throw ServerLayout.failure(.ambiguous, "\(address) names \(open.count) open workspaces.")
        }
    }

    // zen runs git on its own machine, so another machine's workspace never names a checkout here.
    private func parentFolder(of place: ServerLayout.Place) throws(ZenFailure) -> String {
        if let machine = place.machine {
            throw ServerLayout.failure(
                .refused,
                "\(ServerLayout.title(of: place.workspace)) is on \(machine). Run zen worktree in a pane there.")
        }
        return URL(fileURLWithPath: place.workspace.worktree?.parentFolder ?? place.workspace.folder)
            .standardizedFileURL.path
    }

    // Two entries may share a checkout, so a title that names one of them keeps it over the folder they share.
    private func sameFolder(_ folder: String, _ entry: Workspace) -> Bool {
        let spelled = FolderSpelling.spelling(of: folder, among: [[entry.path]])
        return ControlAddress.Workspace(spelled).names(title: "", folder: entry.path.path)
    }

    private func pick(_ address: String) throws(ZenFailure) -> Workspace {
        let spelled: String =
            if case .folder(let path) = ControlAddress.Workspace(address) {
                FolderSpelling.spelling(of: path, among: [entries.map(\.path)])
            } else { address }
        let matches = entries.filter {
            ControlAddress.Workspace(spelled).names(title: $0.title, folder: $0.path.path)
        }
        switch (matches.count, ControlAddress.Workspace(spelled)) {
        case (1, _): return matches[0]
        case (0, .folder(let path)):
            throw ServerLayout.failure(
                .refused, "\(path) is not in the workspaces file. Worktrees are made from a configured workspace.")
        case (0, _): throw ServerLayout.failure(.notFound, "No workspace is open or configured at \(spelled).")
        default: throw ServerLayout.failure(.ambiguous, "\(spelled) names \(matches.count) configured workspaces.")
        }
    }
}
