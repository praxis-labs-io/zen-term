import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import WorktreeKit

// What removing a worktree would lose and stop: its uncommitted files and unheld commits, and the running work and
// window its tabs' closing would end, as the app or this machine's server counts them. Refused in the app's words.
struct WorktreeRemoval {
    let worktree: Worktree
    let state: WorktreeState?
    let closing: ControlError.Details

    // The tabs of this machine's layout that sit in the worktree, as the app closes them: its own workspace, and any
    // tab that opened in its folder.
    static func close(_ worktree: Worktree, in layout: ServerLayout) -> ServerClose {
        let tabs = layout.documents.filter { $0.machine == nil }.flatMap { held in
            held.document.workspaces.flatMap { workspace in
                workspace.tabs.filter { sits(workspace, $0, in: worktree.path) }
            }
        }
        return ServerClose.tabs(tabs, on: nil, named: worktree.name, in: layout)
    }

    static func closing(_ close: ServerClose) -> ControlError.Details {
        let (panes, floats) = close.stopping
        return ControlError.Details(
            panes: panes, floats: floats, closesWindow: close.closesWindow, files: nil, lostCommits: nil)
    }

    private static func sits(_ workspace: LayoutDocument.Workspace, _ tab: LayoutDocument.Tab, in folder: URL) -> Bool {
        let opened = tab.panes.terminals.first?.cwd
        return (workspace.worktree != nil && GitRepo.isInside(URL(fileURLWithPath: workspace.folder), folder))
            || GitRepo.isInside(opened.map { URL(fileURLWithPath: $0) }, folder)
    }

    var refusal: ControlError? {
        let isRunning = !closing.panes.isEmpty || !closing.floats.isEmpty
        guard isRunning || closing.closesWindow || state?.isClean != true else { return nil }
        let details = ControlError.Details(
            panes: closing.panes, floats: closing.floats, closesWindow: closing.closesWindow,
            files: state.map { $0.files.map(\.path) }, lostCommits: state?.lostCommits)
        return ControlError(
            .refused, Self.message(removing: worktree, holding: state, isRunning: isRunning, details), details: details)
    }

    static func message(
        removing worktree: Worktree, holding state: WorktreeState?, isRunning: Bool, _ details: ControlError.Details
    ) -> String {
        var consequences: [String] = []
        if details.closesWindow { consequences.append("close the window") }
        if isRunning { consequences.append(CloseRefusal.stopping(details.panes, details.floats)) }
        guard let state else {
            let unread = "Couldn't read \(worktree.name) to check for uncommitted files or commits."
            guard !consequences.isEmpty else { return unread }
            return "\(unread) Removing it would \(SpokenList.joined(consequences))."
        }
        let lost = [
            state.lostCommits > 0 ? SpokenList.counted(state.lostCommits, "commit") : nil,
            state.files.isEmpty ? nil : SpokenList.counted(state.files.count, "uncommitted file"),
        ].compactMap { $0 }
        if !lost.isEmpty { consequences.append("lose \(SpokenList.joined(lost))") }
        return "Removing \(worktree.name) would \(SpokenList.joined(consequences))."
    }
}
