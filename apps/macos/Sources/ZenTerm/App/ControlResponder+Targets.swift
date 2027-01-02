import ControlProtocol
import Foundation
import TabKit
import WorktreeKit
import ZenTermCore

struct WorkspacePlace {
    let window: WindowController
    let id: WorkspaceID
}

struct TabPlace {
    let window: WindowController
    let id: TabID
}

struct CallerContext {
    let window: WindowController
    let workspace: WorkspaceID
    let tab: TabID?
    let pane: PaneHandle?
}

extension ControlResponder {
    // `caller` falls back to what the person has in front, which a close must never end.
    static func unnamedCloseRefusal(_ request: ControlRequest) -> ControlError? {
        let namesTarget =
            switch request.cmd {
            case .workspaceClose: request.args.workspace != nil
            case .tabClose: request.args.tab != nil
            default: request.args.pane != nil
            }
        return controlUnnamedCloseRefusal(
            command: request.cmd.rawValue, namesTarget: namesTarget, hasCaller: request.caller?.pane != nil
        ).map(ControlError.init)
    }

    func caller(_ request: ControlRequest) -> Result<CallerContext, ControlError> {
        if let token = request.caller?.pane {
            guard let found = openPane(token: token), let workspace = found.window.workspaceID(of: found.tab) else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            return .success(
                CallerContext(window: found.window, workspace: workspace, tab: found.tab, pane: found.pane))
        }
        guard let window = keyWindow() else { return .failure(.noWindow) }
        let workspace = window.activeWorkspaceID
        return .success(
            CallerContext(window: window, workspace: workspace, tab: window.activeTab(of: workspace), pane: nil))
    }

    func workspace(_ address: String?, for request: ControlRequest) -> Result<WorkspacePlace, ControlError> {
        guard let address else {
            return caller(request).flatMap { context in
                guard context.window.workspace(id: context.workspace) != nil else {
                    return .failure(ControlError(.notFound, "No workspace is open on the machine in view."))
                }
                return .success(WorkspacePlace(window: context.window, id: context.workspace))
            }
        }
        return workspace(at: address)
    }

    func workspace(at address: String) -> Result<WorkspacePlace, ControlError> {
        let open = windows().flatMap { window in
            window.runningWorkspaces().compactMap { running in
                running.id.map { (running, WorkspacePlace(window: window, id: $0)) }
            }
        }
        let listed = open.map { running, _ in
            TargetWorkspace(
                title: running.name, folder: running.folder.standardizedFileURL.path,
                isElsewhere: running.machine != nil)
        }
        let spelled = address.hasPrefix("/") ? Self.standardized(address) : address
        return controlWorkspaceTarget(address: address, spelled: spelled, workspaces: listed).found.map { open[$0].1 }
    }

    func tab(_ address: String?, for request: ControlRequest) -> Result<TabPlace, ControlError> {
        guard let address else {
            return caller(request).flatMap { context in
                guard let tab = context.tab else { return .failure(ControlError(.notFound, "No tab is open.")) }
                return .success(TabPlace(window: context.window, id: tab))
            }
        }
        let open = windows().flatMap { window in window.allTabIDs.map { TabPlace(window: window, id: $0) } }
        let listed = open.map { TargetTab(window: Int64($0.window.windowID), tab: Int64($0.id.raw)) }
        return controlTabTarget(address: address, tabs: listed).found.map { open[$0] }
    }
}
