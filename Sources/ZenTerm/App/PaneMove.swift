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
        // The float slot of the tab that holds the pane's parent, nil until `PaneFloatMove` has found it.
        case float(over: TabID?)
    }

    indirect enum Refusal: Error, Equatable {
        case float
        case sameTab, sameDrawer, sameScratch
        case onlyPane
        case otherMachine(String?)
        case offline(String)
        case focusMode
        case noRoom
        case notStarted
        case page
        case noParent, parentClosed, parentAgentEnded
        case otherWindow
        case serverNeedsUpdate(machine: String?)
        case serverFailed(String)
        case serverUnconfirmed
        // The server had already made the pane end with its parent, and could not be set back.
        case endsWithParentNow(after: Refusal)
        case gone
    }
}

extension PaneMove.Refusal {
    var message: String { message(breakingAt: " ") }

    var toast: ToastContent {
        ToastContent(variant: .warning, title: "Move Pane", message: message(breakingAt: "\n"))
    }

    private func message(breakingAt br: String) -> String {
        switch self {
        case .float:
            "A float stays with the pane that started it.\(br)Move a pane from the tab's layout,\(br)a drawer or Scratch."
        case .sameTab: "The pane is already in that tab."
        case .sameDrawer: "The pane is already in that drawer."
        case .sameScratch: "The pane is already in Scratch."
        case .onlyPane: "The pane is the only one in its tab,\(br)so a new tab would hold what this one does."
        case .otherMachine(let machine):
            "That workspace is on\(br)\(machine ?? "this Mac"), and a pane\(br)cannot move to another machine."
        case .offline(let machine): OfflineRefusal.message(machine, breakingAt: br)
        case .focusMode: "That tab is in Focus Mode.\(br)Exit Focus Mode there, then move the pane."
        case .noRoom:
            "That tab has no room for another pane.\(br)Each pane needs \(Int(PaneFloor.width)) pt of width\(br)"
                + "and \(Int(PaneFloor.height)) pt of height."
        case .notStarted: "The pane has not started. Move it once it has."
        case .page: "A page cannot move to a float."
        case .noParent: "No agent started this pane,\(br)so it has no float to move to."
        case .parentClosed: "The pane that started this one is closed,\(br)so it has no float to move to."
        case .parentAgentEnded: "The agent that started this pane has ended,\(br)so it has no float to move to."
        case .otherWindow: "A pane cannot move to another window."
        case .serverNeedsUpdate(let machine):
            "ZenTerm Server on\(br)\(machine ?? "this Mac") is older than\(br)this app. Update it, then move the pane."
        case .serverFailed(let detail):
            "The server did not let the pane\(br)end with its parent:\(br)\(detail)"
        case .serverUnconfirmed: "The server did not answer.\(br)The pane may already end with its parent."
        case .endsWithParentNow(let refusal):
            "\(refusal.message(breakingAt: br))\(br)The pane now ends with its parent."
        case .gone: "The pane or the place it was going closed first."
        }
    }
}
