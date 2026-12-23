import ControlProtocol
import PaneKit
import TabKit

enum PaneMove {
    enum Destination: Equatable {
        case tab(TabID)
        // Nil for the pane's own workspace.
        case newTab(in: WorkspaceID?)
        // Nil for the pane's own tab.
        case drawer(DrawerEdge, of: TabID?)
        // Nil for the pane's own tab.
        case scratch(of: TabID?)
    }

    enum Refusal: Error, Equatable {
        case float
        case sameTab, sameDrawer, sameScratch
        case onlyPane, onlyPaneInLayout
        case otherMachine(String?)
        case offline(String)
        case focusMode
        case noRoom
        case notStarted
        case gone
        // The refusal a close of the tab the move empties answers.
        case endsWork(ControlError)
    }
}

extension PaneMove.Refusal {
    var message: String {
        switch self {
        case .float:
            "A float stays with the pane that started it. Move a pane from "
                + "the tab's layout, a drawer or Scratch."
        case .sameTab: "The pane is already in that tab."
        case .sameDrawer: "The pane is already in that drawer."
        case .sameScratch: "The pane is already in Scratch."
        case .onlyPaneInLayout:
            "The pane is the only one in its tab's layout, and no pane would take its place. The layout needs a pane."
        case .onlyPane: "The pane is the only one in its tab, so a new tab would hold what this one does."
        case .otherMachine(let machine):
            "That workspace is on \(machine ?? "this Mac"), and a pane cannot move to another machine."
        case .offline(let machine): OfflineRefusal.message(machine)
        case .focusMode: "That tab is in Focus Mode. Exit Focus Mode there, then move the pane."
        case .noRoom:
            "That tab has no room for another pane. Each pane needs \(Int(PaneFloor.width)) pt of width and "
                + "\(Int(PaneFloor.height)) pt of height."
        case .notStarted: "The pane has not started. Move it once it has."
        case .gone: "The pane or the place it was going closed first."
        case .endsWork(let close): "It is the last pane in its tab. \(close.message)"
        }
    }

    static func confirm(ending close: ControlError) -> ConfirmPrompt {
        let ends = CloseRefusal.stopping(close.details?.panes ?? [], close.details?.floats ?? [])
        return ConfirmPrompt(
            title: "Move Pane", body: .message("Moving this pane will close its tab and \(ends)."),
            confirmLabel: "Move", start: .onConfirm)
    }

    var toast: ToastContent { ToastContent(variant: .warning, title: "Move Pane", message: message) }
}
