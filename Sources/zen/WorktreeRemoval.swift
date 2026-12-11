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
    // tab that opened in its folder. A document this zen can't read would hide them, so it refuses.
    static func close(_ worktree: Worktree, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        if let unread = layout.unreadable[nil] { throw unread }
        let tabs = layout.documents.filter { $0.machine == nil }.flatMap { held in
            held.document.workspaces.flatMap { workspace in
                workspace.tabs.filter {
                    sits(workspace, $0, in: worktree.path, opened: openedFolder(of: $0, in: layout))
                }
            }
        }
        return ServerClose.tabs(tabs, on: nil, named: worktree.name, in: layout)
    }

    // The folder the tab's first pane started in, as its terminal records it; the document's folder only when the
    // server keeps no record of the terminal.
    private static func openedFolder(of tab: LayoutDocument.Tab, in layout: ServerLayout) -> String? {
        let first = tab.panes.terminals.first
        let started = first?.terminal.flatMap { address in layout.terminals.first { $0.address == address }?.cwd }
        return started ?? first?.cwd
    }

    static func closing(_ close: ServerClose) -> ControlError.Details {
        let (panes, floats) = close.stopping
        return ControlError.Details(
            panes: panes, floats: floats, closesWindow: close.closesWindow, files: nil, lostCommits: nil)
    }

    private static func sits(
        _ workspace: LayoutDocument.Workspace, _ tab: LayoutDocument.Tab, in folder: URL, opened: String?
    ) -> Bool {
        (workspace.worktree != nil && GitRepo.isInside(URL(fileURLWithPath: workspace.folder), folder))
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
