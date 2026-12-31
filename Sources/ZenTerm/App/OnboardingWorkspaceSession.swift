import AppKit
import TerminalKit
import WorktreeKit

struct OnboardingWorkspaceSession {
    let windows: [WindowController]
    let target: WindowController?
    let untouchedHome: WorkspacePlace?
    let isRestoring: Bool
    let fallbackHome: WindowController?
    var zen: () -> URL? = { ZenProgram.url() }

    var snapshot: OnboardingWorkspaceSetup.Session {
        let rows = windows.flatMap { window in
            window.runningWorkspaces().compactMap { workspace -> OnboardingWorkspaceSetup.Row? in
                if window === untouchedHome?.window, workspace.id == untouchedHome?.id { return nil }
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
        starting launch: OnboardingWorkspaceSetup.Launch? = nil
    ) -> Bool {
        guard !isRestoring, let target else { return false }
        var started: WorkspacePlace?
        var lessonProgram: PaneProgram?
        switch launch {
        case .agent(let request):
            started = start(request, in: target, configured: configured)
            guard started != nil else { return false }
        case .lesson(let lesson):
            lessonProgram = zen().map { lesson.program(zen: $0, shell: ShellMachine.thisMac.shellArgv[0]) }
            guard lessonProgram != nil else { return false }
        case nil: break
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
        if let lessonProgram { started = openLesson(lessonProgram, in: target) }
        let first = started ?? result.landings.first
        let landing = first?.window ?? target
        if !result.missing.isEmpty {
            landing.showToast(
                ToastContent(
                    variant: .warning, title: result.missing.count == 1 ? "Folder Not Found" : "Folders Not Found",
                    message: result.missing.map { HomeFolder.abbreviating($0.path) }.joined(separator: "\n")))
        }
        guard let first else { return true }
        landing.activate(first.id, transition: .instant)
        if tour.isKeyWindow, landing.window.isMiniaturized { landing.window.deminiaturize(nil) }
        tour.returnFocus(to: landing.window)
        if let home = untouchedHome, lessonProgram == nil || !result.landings.isEmpty {
            if ([first] + result.landings).contains(where: { $0.window === home.window && $0.id == home.id }) {
                home.window.markUsed()
            } else {
                home.window.removeWorkspace(home.id, by: .agent)
            }
        }
        return true
    }

    // `open` calls it after the folders, so a chosen home folder never reuses the lesson's workspace.
    private func openLesson(_ program: PaneProgram, in host: WindowController) -> WorkspacePlace {
        let id = host.workspacesCoordinator.openUnconfiguredWorkspace(
            at: ShellLaunch.defaultCWD, named: OnboardingLesson.workspaceName, firstProgram: program)
        return WorkspacePlace(window: host, id: id)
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
        let home = untouchedHome.map { OnboardingWorkspaceList.OpenWorkspace(window: $0.window.windowID, id: $0.id) }
        for window in windows {
            if let workspace = window.workspaces.first(where: {
                OnboardingWorkspaceList.OpenWorkspace(window: window.windowID, id: $0.id)
                    .matches(address, at: .init($0.folder, on: $0.machineID), excluding: home)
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
