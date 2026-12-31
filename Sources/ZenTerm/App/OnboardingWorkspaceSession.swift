import AppKit
import TerminalKit
import WorktreeKit

struct OnboardingWorkspaceSession {
    let windows: [WindowController]
    let target: WindowController?
    let untouchedHome: WindowController?
    let isRestoring: Bool
    let fallbackHome: WindowController?

    var snapshot: OnboardingWorkspaceSetup.Session {
        let rows = windows.flatMap { window in
            window.runningWorkspaces().compactMap { workspace -> OnboardingWorkspaceSetup.Row? in
                if window === untouchedHome { return nil }
                let isCurrent =
                    window === target && window !== fallbackHome && !window.machines.isOnEmptyMachine
                    && workspace.id == window.activeWorkspaceID
                return OnboardingWorkspaceSetup.Row(workspace, isCurrent: isCurrent)
            }
        }
        return OnboardingWorkspaceSetup.Session(
            rows: rows, isReady: !isRestoring && target != nil, hasWindow: target != nil)
    }

    func open(
        _ folders: [URL], existing: Set<URL>, configured: [Workspace], returningTo tour: ShowcaseWindow,
        starting request: OnboardingAgentStart? = nil
    ) -> Bool {
        guard !isRestoring, let target else { return false }
        let home = untouchedHome.map { WorkspacePlace(window: $0, id: $0.activeWorkspaceID) }
        var started: WorkspacePlace?
        if let request {
            started = start(request, in: target, configured: configured)
            guard started != nil else { return false }
        }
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
        let first = started ?? result.landings.first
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
            if ([first] + result.landings).contains(where: { $0.window === home.window && $0.id == home.id }) {
                home.window.markUsed()
            } else {
                home.window.removeWorkspace(home.id, by: .agent)
            }
        }
        return true
    }

    private func start(
        _ request: OnboardingAgentStart, in host: WindowController, configured: [Workspace]
    ) -> WorkspacePlace? {
        let opening = host.workspacesCoordinator
        return request.open(
            find: displayedWorkspace,
            reopen: { address in
                guard let entry = configured.first(where: { OnboardingWorkspaceList.Address($0.path) == address })
                else { return nil }
                return WorkspacePlace(window: host, id: opening.openConfiguredWorkspace(entry))
            },
            append: { place, folder, program in
                guard let tab = place.window.openTab(in: place.id, cwd: folder, command: program) else { return nil }
                place.window.reveal(tab)
                return place
            },
            create: { target, program in
                let id = opening.openUnconfiguredWorkspace(
                    at: target.folder, named: target.name, firstProgram: program)
                return WorkspacePlace(window: host, id: id)
            })
    }

    private func displayedWorkspace(
        at address: OnboardingWorkspaceList.Address, matching shown: OnboardingWorkspaceList.OpenWorkspace?
    ) -> WorkspacePlace? {
        guard let shown else { return openWorkspace(at: address) }
        guard let window = windows.first(where: { $0.windowID == shown.window }),
            let workspace = window.workspace(id: shown.id),
            OnboardingWorkspaceList.Address(workspace.folder, on: workspace.machineID) == address
        else { return nil }
        return WorkspacePlace(window: window, id: workspace.id)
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
