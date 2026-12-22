import ControlProtocol
import Foundation
import LayoutKit
import PaneKit
import ServerKit
import TabKit
import TerminalKit

extension TabPlace {
    // Takes window directly because Swift 6.4 release builds falsely flag a temporary TabPlace as a dead weak store.
    static func focusedPane(of id: TabID, in window: WindowController) -> PaneHandle? {
        guard let tab = window.controller(id) else { return nil }
        if window.floats.showsScratch(in: id) {
            return window.controlCoordinator.panes(in: id, of: tab).first { $0.location == .scratch }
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

    func focus(token: Int) {
        window.reveal(id)
        if window.floats.scratch(in: id)?.token == token { return window.floats.revealScratch(in: id) }
        if window.floats.isOpen { window.floats.close() }
        window.controller(id)?.focusPane(token: token)
    }

    func openAuxiliary(_ args: ControlArgs, edge: DrawerEdge?) -> Result<PaneHandle, ControlError> {
        guard let tab = window.controller(id), let workspace = window.workspace(of: id) else {
            return .failure(ControlError(.notFound, "That tab is gone."))
        }
        let existing = if let edge { tab.drawerHandle(edge) } else { window.floats.scratch(in: id) }
        if let existing {
            guard existing.page == nil else {
                let holder = edge == nil ? "Scratch" : "The drawer"
                return .failure(
                    ControlError(
                        .refused,
                        "\(holder) holds page \(existing.token), so no shell can start there. Close it first."))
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
            Self.startScratch(
                in: tab, of: id, in: window, command: args.command, cwd: folder, on: machine, requiresServer: true)
            opened = window.floats.scratch(in: id)
        }
        guard let opened else { return .failure(ControlError(.refused, "The pane could not start.")) }
        return .success(opened)
    }

    // Two Macs can each start a Scratch in one tab. The tab's own stays, and the one found joins the end of its layout.
    static func adoptScratch(_ terminal: LiveTerminal, key: UUID, in window: WindowController) -> Bool {
        guard let id = window.allTabIDs.first(where: { window.controller($0)?.key == key }),
            let tab = window.controller(id)
        else { return false }
        let shown = window.floats.showsScratch(in: id)
        guard window.floats.canRestoreScratch(in: id) else {
            let own = window.floats.releaseScratch(in: id)
            startScratch(
                in: tab, of: id, in: window, command: nil, cwd: URL(fileURLWithPath: terminal.cwd), on: tab.machine(),
                reattaching: terminal)
            let found = window.floats.releaseScratch(in: id)
            own.map { window.floats.receiveScratch($0, in: id, on: tab.machine(), size: scratchSize(in: window)) }
            if shown { window.floats.revealScratch(in: id) }
            found.map { window.workspacesCoordinator.joinLayout($0, of: id) }
            return true
        }
        window.floats.endScratch(in: id, by: .agent)
        Self.startScratch(
            in: tab, of: id, in: window, command: nil, cwd: URL(fileURLWithPath: terminal.cwd), on: tab.machine(),
            reattaching: terminal)
        if shown { window.floats.revealScratch(in: id) }
        return true
    }

    static func restoreScratch(
        _ stored: LayoutDocument.Terminal, in id: TabID, of window: WindowController, transit: LayoutTransit
    ) {
        guard let tab = window.controller(id) else { return }
        let folder = stored.cwd.map { URL(fileURLWithPath: $0) }
        var record = PaneRecord()
        stored.record?.apply(to: &record)
        let arrived =
            transit.take(stored)
            ?? stored.page.map { tab.restoredScratchPage($0, in: folder, record: record) }
        if let arrived {
            return window.floats.receiveScratch(
                arrived, in: id, on: tab.machine(), size: scratchSize(in: window))
        }
        startScratch(
            in: tab, of: id, in: window, command: nil, cwd: folder, on: tab.machine(), restoring: stored.pane,
            record: record)
    }

    // As a drawer: another writer's document ends a Scratch terminal only to put another pane there, and a page once it
    // drops the page's token.
    static func applyScratch(
        of listed: LayoutDocument.Tab, to id: TabID, in window: WindowController, transit: LayoutTransit,
        layout: IncomingLayout, wasShown: Bool
    ) {
        let floats = window.floats
        let stored = listed.scratch
        if let own = floats.scratch(in: id) {
            if keepsScratch(own, for: stored, address: layout.address) {
                guard let navigated = stored?.page, own.page?.follow(navigated) == true else { return }
                var record = PaneRecord()
                stored?.record?.apply(to: &record)
                let folder = stored?.cwd.map { URL(fileURLWithPath: $0) }
                return floats.takeScratchPage(in: id, record: record, folder: folder)
            }
            own.surface.map { layout.detach([$0]) }
            floats.endScratch(in: id, by: .agent)
        }
        guard let stored else { return }
        if stored.page != nil || transit.holds(stored) {
            restoreScratch(stored, in: id, of: window, transit: transit)
        } else if isOnlyInScratch(stored, of: listed) {
            restoreScratch(
                window.controlCoordinator.adopting(stored, from: transit), in: id, of: window, transit: transit)
        }
        if wasShown { floats.revealScratch(in: id) }
    }

    // A Scratch with no address yet has nothing to attach, and a merge can leave one address in two places.
    private static func isOnlyInScratch(_ stored: LayoutDocument.Terminal, of tab: LayoutDocument.Tab) -> Bool {
        guard let address = stored.terminal else { return false }
        return tab.terminals.filter { $0.terminal == address }.count == 1
    }

    private static func keepsScratch(
        _ own: PaneHandle, for stored: LayoutDocument.Terminal?, address: (TerminalSurface) -> String?
    ) -> Bool {
        if let page = own.page { return own.token == stored?.page?.token && page.agentID == stored?.page?.agentID }
        guard stored?.page == nil else { return false }
        guard let shown = own.surface.flatMap(address), let named = stored?.terminal else { return true }
        return shown == named
    }

    static func scratchSize(in window: WindowController) -> NSSize {
        ToolFloat.paneContentSize(in: window.floatPaneSize)
    }

    // Takes window directly because Swift 6.4 release builds falsely flag a temporary TabPlace as a dead weak store.
    private static func startScratch(
        in tab: TabController, of id: TabID, in window: WindowController, command: String?, cwd: URL?,
        on machine: ShellMachine, reattaching terminal: LiveTerminal? = nil, restoring token: Int? = nil,
        record: PaneRecord = PaneRecord(), requiresServer: Bool = false
    ) {
        guard let workspace = window.workspace(of: id) else { return }
        let folder = cwd ?? tab.sessionCWD
        var launch =
            command.map { ShellLaunch.program($0, cwd: folder, env: tab.workspaceEnv, on: machine) }
            ?? ShellLaunch.shell(cwd: folder, env: tab.workspaceEnv, on: machine)
        launch.backingScale = window.window.backingScaleFactor
        let start = window.paneLauncher.start(
            labels: ServerLabel.forTool(tab: tab.key, workspace: workspace.key), reattaching: terminal?.address,
            requiresServer: requiresServer)
        window.floats.startScratch(
            in: id, config: launch, on: machine, size: scratchSize(in: window),
            restoring: token ?? terminal?.labels[ServerLabel.pane].flatMap(Int.init), keepsOnRestore: true,
            record: record, command: command, start: start)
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
