import AppKit
import TerminalKit
import WorktreeKit

struct OnboardingWorkspaceSession {
    let windows: [WindowController]
    let target: WindowController?
    let untouchedHome: WindowController?
    let isRestoring: Bool

    var snapshot: OnboardingWorkspaceSetup.Session {
        let rows = windows.flatMap { window in
            window.runningWorkspaces().compactMap { workspace -> OnboardingWorkspaceSetup.Row? in
                if window === untouchedHome { return nil }
                return OnboardingWorkspaceSetup.Row(
                    workspace, isCurrent: window === target && workspace.id == window.activeWorkspaceID)
            }
        }
        return OnboardingWorkspaceSetup.Session(
            rows: rows, isReady: !isRestoring && target != nil, hasWindow: target != nil)
    }

    func open(_ folders: [URL], existing: Set<URL>, configured: [Workspace], returningTo tour: ShowcaseWindow) -> Bool {
        guard !isRestoring, let target else { return false }
        let home = untouchedHome.map { WorkspacePlace(window: $0, id: $0.activeWorkspaceID) }
        let result = OnboardingFolderOpen.apply(
            folders, existing: existing, configured: configured,
            reuse: { address in openWorkspace(at: address) },
            create: { folder, entry in
                let opening = target.workspacesCoordinator
                let id =
                    entry.map { opening.openConfiguredWorkspace($0) }
                    ?? opening.openUnconfiguredWorkspace(at: folder)
                return WorkspacePlace(window: target, id: id)
            })
        let first = result.landings.first
        let landing = first?.window ?? target
        if !result.missing.isEmpty {
            landing.showToast(
                ToastContent(
                    variant: .warning, title: result.missing.count == 1 ? "Folder Not Found" : "Folders Not Found",
                    message: result.missing.map { PathDisplay.abbreviatingHome($0.path) }.joined(separator: "\n")))
        }
        guard let first else { return true }
        landing.activate(first.id, transition: .instant)
        if tour.isKeyWindow, landing.window.isMiniaturized { landing.window.deminiaturize(nil) }
        tour.returnFocus(to: landing.window)
        if let home {
            if result.landings.contains(where: { $0.window === home.window && $0.id == home.id }) {
                home.window.markUsed()
            } else {
                home.window.removeWorkspace(home.id, by: .agent)
            }
        }
        return true
    }

    private func openWorkspace(at address: OnboardingWorkspaceList.Address) -> WorkspacePlace? {
        for window in windows {
            if let workspace = window.workspaces.first(where: {
                OnboardingWorkspaceList.Address($0.folder, on: $0.machineID) == address
            }) {
                return WorkspacePlace(window: window, id: workspace.id)
            }
        }
        return nil
    }

    static func loadRemote(
        among machines: [TerminalKit.Machine], through server: TerminalServer?,
        then done: @escaping ([OnboardingWorkspaceSetup.Row]) -> Void
    ) {
        let connected = machines.filter { $0.state == .connected }
        guard !connected.isEmpty else { return done([]) }
        var byIndex: [Int: [OnboardingWorkspaceSetup.Row]] = [:]
        for (index, machine) in connected.enumerated() {
            MachineWorkspaces.configured(on: machine.name, among: machines, through: server) { entries in
                byIndex[index] = (entries ?? []).map {
                    OnboardingWorkspaceSetup.Row(
                        folder: $0.path, name: $0.title, state: .closed, machine: machine.name, machineID: machine.id)
                }
                if byIndex.count == connected.count {
                    done(connected.indices.flatMap { byIndex[$0] ?? [] })
                }
            }
        }
    }
}
