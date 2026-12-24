import AppKit
import PaneKit
import ServerKit
import TerminalKit

// Dock turns an agent float into a tiled pane at the end of its tab's root run that outlives its parent.
// `PaneFloatMove` turns it back.
@MainActor
struct FloatDock {
    indirect enum Refusal: Error, Equatable {
        case notAgentFloat
        case notStarted
        case focusMode
        case otherMachine(String?)
        case noRoom
        case serverNeedsUpdate(machine: String?)
        case serverFailed(String)
        case serverUnconfirmed
        // The server had already let the float outlive its parent, and could not be set back.
        case outlivesParentNow(after: Refusal)
        case closed
    }

    // As a terminal's address names it, nil for this Mac.
    let workspaceMachine: String?
    let address: (TerminalSurface) -> String?
    let outliveParent: (String) async throws -> Void
    let endWithParent: (String) async throws -> Void

    // The server call is the one step that fails for a reason the app cannot see first, so it runs before the float
    // changes, and a float it refused stays as it was. A float refused after it, by a tab that filled while the call was
    // out, is set back to end with its parent. One whose set-back failed or lost its answer is recorded as outliving it,
    // so the app never closes a float its server may have kept.
    func dock(_ token: Int, in tab: TabController, beforeRelease: () -> Void = {}) async -> Refusal? {
        guard let float = tab.paneHandles.first(where: { $0.token == token }), float.location == .float,
            let surface = float.surface
        else { return .notAgentFloat }
        guard let at = address(surface) else { return .notStarted }
        let machine = TerminalAddress.machine(of: at)
        guard machine == workspaceMachine else { return .otherMachine(machine) }
        if let refusal = tab.dockRefusal(float: token) { return refusal }
        do {
            try await outliveParent(at)
        } catch let error as ParentCallUnsupported {
            return .serverNeedsUpdate(machine: error.machine)
        } catch is ParentCallUnconfirmed {
            return .serverUnconfirmed
        } catch {
            return .serverFailed(error.localizedDescription)
        }
        guard let late = tab.dock(float: token, beforeRelease: beforeRelease) else { return nil }
        guard !float.record.outlivesParent else { return late }
        do {
            try await endWithParent(at)
            return late
        } catch {
            guard tab.paneHandles.contains(where: { $0.token == token }) else { return late }
            tab.updateRecord(pane: token) { $0.outlivesParent = true }
            return error is ParentCallUnconfirmed ? .serverUnconfirmed : .outlivesParentNow(after: late)
        }
    }
}

extension FloatDock.Refusal {
    var message: String { message(breakingAt: " ") }

    var toast: ToastContent {
        ToastContent(variant: .warning, title: "Dock Float", message: message(breakingAt: "\n"))
    }

    private func message(breakingAt br: String) -> String {
        switch self {
        case .notAgentFloat: "Open a float pane, then dock it."
        case .notStarted: "The float's terminal has not started."
        case .focusMode: "The tab is in Focus Mode.\(br)Exit Focus Mode, then dock the float."
        case .otherMachine(let machine):
            "The float runs on \(machine ?? "this Mac").\(br)A tab's panes all run on\(br)its workspace's machine."
        case .noRoom:
            "The tab has no room for another pane.\(br)Each pane needs \(Int(PaneFloor.width)) pt of width\(br)"
                + "and \(Int(PaneFloor.height)) pt of height."
        case .serverNeedsUpdate(let machine):
            "ZenTerm Server on\(br)\(machine ?? "this Mac") is older than\(br)this app. Update it, then dock the float."
        case .serverFailed(let detail):
            "The server did not let the float\(br)outlive its parent:\(br)\(detail)"
        case .serverUnconfirmed: "The server did not answer.\(br)The float may already outlive its parent."
        case .outlivesParentNow(let refusal):
            "\(refusal.message(breakingAt: br))\(br)The float now outlives its parent."
        case .closed: "The float closed before it docked."
        }
    }
}
