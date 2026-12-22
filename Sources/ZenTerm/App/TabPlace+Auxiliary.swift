import ControlProtocol
import Foundation
import ServerKit
import TabKit
import TerminalKit

extension TabPlace {
    // Takes window directly because Swift 6.4 release builds falsely flag a temporary TabPlace as a dead weak store.
    static func focusedPane(of id: TabID, in window: WindowController) -> PaneHandle? {
        guard let tab = window.controller(id) else { return nil }
        if let scratch = window.floats.scratch(in: id), scratch.surface === window.floats.shownSurface {
            return scratch
        }
        let focused = window.floats.shownPaneSurface.flatMap { tab.isFloatPane($0) ? $0 : nil } ?? tab.focusedSurfaceID
        return tab.paneHandles.first { $0.surfaceID == focused }
    }

    func focus(_ surface: SurfaceID) {
        window.reveal(id)
        let tab = window.controller(id)
        let scratch = window.floats.scratch(in: id)?.surfaceID == surface
        if scratch || tab?.isFloatPane(surface) == true {
            window.forms.cancelConfirm(navigating: true)
            guard !window.isConfirmOpen else { return }
            if scratch { return window.floats.reveal(surface) }
            guard let view = tab?.surface(surface) else { return }
            let docks = window.controlCoordinator.runsOnWorkspaceMachine(view, in: id)
            window.floats.showPane(view, id: surface, tab: id, docks: docks)
            return
        }
        if window.floats.isOpen { window.floats.close() }
        tab?.focus(surface: surface)
    }

    func openAuxiliary(_ args: ControlArgs, edge: DrawerEdge?) -> Result<PaneHandle, ControlError> {
        guard let tab = window.controller(id), let workspace = window.workspace(of: id) else {
            return .failure(ControlError(.notFound, "That tab is gone."))
        }
        let existing = if let edge { tab.drawerHandle(edge) } else { window.floats.scratch(in: id) }
        if let existing {
            guard existing.page == nil else {
                return .failure(
                    ControlError(
                        .refused,
                        "The drawer holds page \(existing.token), so no shell can start there. Close it first."))
            }
            guard args.command == nil else {
                return .failure(ControlError(.refused, "Pane \(existing.token) is already running."))
            }
            return .success(existing)
        }
        let machine = tab.machine()
        let folder: URL?
        switch Self.launchFolder(args.cwd, on: machine) {
        case .success(let cwd): folder = cwd
        case .failure(let error): return .failure(error)
        }
        let opened: PaneHandle?
        if let edge {
            let start = window.paneLauncher.start(
                labels: ServerLabel.forPane(tab: tab.key, workspace: workspace.key), requiresServer: true)
            tab.startDrawer(edge, command: args.command, cwd: folder, start: start)
            opened = tab.drawerHandle(edge)
        } else {
            Self.startScratch(in: tab, of: id, in: window, command: args.command, cwd: folder, on: machine)
            opened = window.floats.scratch(in: id)
        }
        guard let opened else { return .failure(ControlError(.refused, "The pane could not start.")) }
        return .success(opened)
    }

    static func adoptScratch(_ terminal: LiveTerminal, key: UUID, in window: WindowController) -> Bool {
        guard let id = window.allTabIDs.first(where: { window.controller($0)?.key == key }),
            let tab = window.controller(id), window.floats.canRestoreScratch(in: id)
        else { return false }
        let shown =
            window.floats.scratch(in: id)?.surface === window.floats.shownSurface
            && window.floats.shownSurface != nil
        window.floats.endScratch(in: id, by: .agent)
        Self.startScratch(
            in: tab, of: id, in: window, command: nil, cwd: URL(fileURLWithPath: terminal.cwd), on: tab.machine(),
            reattaching: terminal)
        if shown, let surface = window.floats.scratch(in: id)?.surfaceID { window.floats.reveal(surface) }
        return true
    }

    // Takes window directly because Swift 6.4 release builds falsely flag a temporary TabPlace as a dead weak store.
    private static func startScratch(
        in tab: TabController, of id: TabID, in window: WindowController, command: String?, cwd: URL?,
        on machine: ShellMachine, reattaching terminal: LiveTerminal? = nil
    ) {
        guard let workspace = window.workspace(of: id) else { return }
        let folder = cwd ?? tab.sessionCWD
        var launch =
            command.map { ShellLaunch.program($0, cwd: folder, env: tab.workspaceEnv, on: machine) }
            ?? ShellLaunch.shell(cwd: folder, env: tab.workspaceEnv, on: machine)
        launch.backingScale = window.window.backingScaleFactor
        let start = window.paneLauncher.start(
            labels: ServerLabel.forTool(tab: tab.key, workspace: workspace.key), reattaching: terminal?.address,
            requiresServer: terminal == nil)
        window.floats.startScratch(
            in: id, config: launch, on: machine, size: ToolFloat.paneContentSize(in: window.floatPaneSize),
            restoring: terminal?.labels[ServerLabel.pane].flatMap(Int.init), keepsOnRestore: true, command: command,
            start: start)
    }

    private static func launchFolder(_ cwd: String?, on machine: ShellMachine) -> Result<URL?, ControlError> {
        guard let cwd else { return .success(nil) }
        if cwd.hasPrefix("/") { return .success(URL(fileURLWithPath: cwd, isDirectory: true)) }
        if cwd == "~" || cwd.hasPrefix("~/"), let home = machine.home {
            return .success(
                cwd == "~" ? home : home.appendingPathComponent(String(cwd.dropFirst(2)), isDirectory: true))
        }
        return .failure(ControlError(.badRequest, "Use an absolute folder or a folder under the machine's home."))
    }
}
