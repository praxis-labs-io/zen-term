import AppKit
import LayoutKit
import PaneKit
import ServerKit
import TerminalKit

// Dock turns an agent float into a tiled pane at the end of its tab's root run that outlives its parent. Nothing
// turns it back.
@MainActor
struct FloatDock {
    enum Refusal: Error, Equatable {
        case notAgentFloat
        case notStarted
        case focusMode
        case otherMachine(String?)
        case noRoom
        case serverNeedsUpdate(machine: String?)
        case serverFailed(String)
        case closed
    }

    let floatArea: NSSize
    // As a terminal's address names it, nil for this Mac.
    let workspaceMachine: String?
    let address: (TerminalSurface) -> String?
    let outliveParent: (String) async throws -> Void
    let detach: ([TerminalSurface]) -> Void
    let reattaching: (LayoutDocument.Terminal) -> LayoutDocument.Terminal
    let adopting: (LayoutDocument.Terminal) -> LayoutDocument.Terminal

    // The server call is the one step that fails for a reason the app cannot see first, so it runs before the float
    // changes, and a float it refused stays as it was. Nothing takes the call back, so a tab that fills while it is
    // out leaves a float that outlives its parent.
    func dock(_ token: Int, in tab: TabController) async -> Refusal? {
        guard let float = tab.paneHandles.first(where: { $0.token == token }), float.location == .float,
            let surface = float.surface
        else { return .notAgentFloat }
        guard let at = address(surface) else { return .notStarted }
        let machine = TerminalAddress.machine(of: at)
        guard machine == workspaceMachine else { return .otherMachine(machine) }
        if let refusal = tab.dockRefusal(float: token, address: address) { return refusal }
        do {
            try await outliveParent(at)
        } catch let error as OutliveParentUnsupported {
            return .serverNeedsUpdate(machine: error.machine)
        } catch {
            return .serverFailed(error.localizedDescription)
        }
        return tab.dock(
            float: token, floatArea: floatArea, address: address, detach: detach, reattaching: reattaching,
            adopting: adopting)
    }
}

extension FloatDock.Refusal {
    var message: String {
        switch self {
        case .notAgentFloat: "Open a float pane, then dock it."
        case .notStarted: "A terminal in the tab has not started. Dock the float once it has."
        case .focusMode: "The tab is in Focus Mode. Exit Focus Mode, then dock the float."
        case .otherMachine(let machine):
            "The float runs on \(machine ?? "this Mac"). A tab's panes all run on its workspace's machine."
        case .noRoom:
            "The tab has no room for another pane. Each pane needs \(Int(PaneFloor.width)) pt of width and "
                + "\(Int(PaneFloor.height)) pt of height."
        case .serverNeedsUpdate(let machine):
            "ZenTerm Server on \(machine ?? "this Mac") is older than this app. Update it, then dock the float."
        case .serverFailed(let detail): "The server did not let the float outlive its parent: \(detail)"
        case .closed: "The float closed before it docked."
        }
    }

    var toast: ToastContent { ToastContent(variant: .warning, title: "Dock Float", message: message) }
}
