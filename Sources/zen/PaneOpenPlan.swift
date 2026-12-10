import ControlProtocol
import Foundation
import ServerKit

// What `zen pane split`, `zen tab new` and `zen workspace new` ask this machine's server to start: a shell, or a command
// that drops to that shell when it ends, as the app opens a pane, labeled for the place an app puts it.
struct PaneOpenPlan {
    // The workspace a new tab opens in, as the app's view or the layout document names it.
    struct Workspace {
        let key: String
        // The machine whose workspace it is, nil for this one.
        let machine: String?
        let environment: [String: String]?
        // Whether the caller's pane is in it, so the tab starts in zen's own folder.
        let holdsCaller: Bool
    }

    let request: TerminalRunRequest

    var token: Int { request.labels[ServerLabel.pane].flatMap(Int.init) ?? 0 }
    var tab: String { request.labels[ServerLabel.tab] ?? "" }
    var workspace: String { request.labels[ServerLabel.workspace] ?? "" }
    // The pane a split opens beside, as the app's `pane.can_split` checks it.
    let besidePane: String?

    static func split(
        _ direction: PaneDirection, running command: String?, beside address: ControlAddress.Pane?,
        in panes: ServerPanes, launch: PaneRunPlan.Launch, token: (Int) -> Int = { $0 }
    ) throws(ZenFailure) -> PaneOpenPlan {
        guard address != nil || panes.live.caller != nil else {
            throw ServerLayout.failure(
                .badRequest, "Name the pane to split with --pane: outside a pane, zen has no pane of its own.")
        }
        let target: ServerTerminal
        do {
            target = try panes.live.pane(address)
        } catch {
            let machine = shownAddress(of: address, in: panes.shown).flatMap(TerminalAddress.machine(of:))
            if let machine, isOffline(machine, in: panes.live) { throw .app(OfflineRefusal.message(machine)) }
            throw error
        }
        try onThisMachine(TerminalAddress.machine(of: target.address), in: panes.live) {
            "Pane \(target.address) runs on \($0), and zen pane split opens its pane on this machine."
        }
        if let kind = unsplittable(target, in: panes) {
            throw ServerLayout.failure(
                .badRequest, "Pane \(panes.listing(target).argument) is a \(kind), and a \(kind) does not split.")
        }
        guard let tab = target.labels[ServerLabel.tab] else {
            throw ServerLayout.failure(
                .notFound, "Pane \(panes.listing(target).argument) is in no tab, so nothing can open beside it.")
        }
        let besideCaller = target.address == panes.live.caller
        var request = launched(
            command, cwd: besideCaller ? launch.folder : PaneRunPlan.folder(of: target), launch: launch)
        request.labels[ServerLabel.place] = "\(direction.rawValue):\(target.address)"
        request.labels[ServerLabel.tab] = tab
        request.labels[ServerLabel.workspace] = target.labels[ServerLabel.workspace]
        let environment = PaneRunPlan.shownTab(tab, in: panes.shown)?.environment
        return PaneOpenPlan(
            request: finished(request, environment: environment, explicitCWD: false, in: panes, launch, token),
            besidePane: target.address)
    }

    // A drawer or a float, as the app shows it, else as its layout document or its own label places it.
    private static func unsplittable(_ target: ServerTerminal, in panes: ServerPanes) -> String? {
        let listed = panes.listing(target)
        let tabs = panes.live.documents.flatMap { $0.document.workspaces.flatMap(\.tabs) }
        let drawers = tabs.flatMap { [$0.drawers.bottom, $0.drawers.right].compactMap(\.?.terminal) }
        if listed.drawer != nil || drawers.contains(target.address) { return "drawer" }
        let floats = tabs.flatMap { $0.floats.compactMap(\.pane.terminal) }
        let tree = tabs.contains { $0.panes.terminals.contains { $0.terminal == target.address } }
        let labeled = target.labels[ServerLabel.place] == "float" && !tree
        return listed.float == true || floats.contains(target.address) || labeled ? "float" : nil
    }

    static func tab(
        running command: String?, in workspace: Workspace, cwd: String?, panes: ServerPanes,
        launch: PaneRunPlan.Launch, token: (Int) -> Int = { $0 }
    ) throws(ZenFailure) -> PaneOpenPlan {
        try onThisMachine(workspace.machine, in: panes.live) {
            "That workspace is on \($0), and zen tab new opens its tab on this machine."
        }
        var request = launched(
            command, cwd: cwd ?? (workspace.holdsCaller ? launch.folder : launch.facts.home), launch: launch)
        request.labels[ServerLabel.place] = "tab"
        request.labels[ServerLabel.tab] = UUID().uuidString
        request.labels[ServerLabel.workspace] = workspace.key
        return PaneOpenPlan(
            request: finished(
                request, environment: workspace.environment, explicitCWD: cwd != nil, in: panes, launch, token),
            besidePane: nil)
    }

    static func workspace(
        at folder: String?, title: String?, panes: ServerPanes, launch: PaneRunPlan.Launch,
        token: (Int) -> Int = { $0 }
    ) -> PaneOpenPlan {
        var request = launched(nil, cwd: folder ?? launch.facts.home, launch: launch)
        request.labels[ServerLabel.place] = "workspace"
        request.labels[ServerLabel.tab] = UUID().uuidString
        request.labels[ServerLabel.workspace] = UUID().uuidString
        request.labels[ServerLabel.title] = title.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        return PaneOpenPlan(
            request: finished(request, environment: nil, explicitCWD: true, in: panes, launch, token),
            besidePane: nil)
    }

    // An offline machine's terminals leave the server's listing, and the app's view still shows their panes.
    private static func shownAddress(of address: ControlAddress.Pane?, in shown: ViewResult?) -> String? {
        let panes = shown?.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } } ?? []
        switch address {
        case .token(let token)?: return panes.first { $0.token == token }?.address
        case .name(let name)?: return panes.first { $0.name == name }?.address
        case nil: return nil
        }
    }

    // An offline machine's workspaces can't change, as the app's controls refuse them.
    private static func onThisMachine(
        _ machine: String?, in layout: ServerLayout, otherwise refusal: (String) -> String
    ) throws(ZenFailure) {
        guard let machine else { return }
        if isOffline(machine, in: layout) { throw .app(OfflineRefusal.message(machine)) }
        throw ServerLayout.failure(.badRequest, refusal(machine))
    }

    private static func isOffline(_ machine: String, in layout: ServerLayout) -> Bool {
        layout.machines.contains { $0.name == machine && ServerMachine.offlineStates.contains($0.state) }
    }

    // A pane the app opens restarts in its shell when its terminal is lost, and a command drops to that shell.
    private static func launched(_ command: String?, cwd: String?, launch: PaneRunPlan.Launch) -> TerminalRunRequest {
        let argv =
            command.flatMap { $0.isEmpty ? nil : $0 }.map {
                PaneLaunchScript.argv(running: $0, in: launch.shell, closesOnExit: false, marksExit: false)
            } ?? launch.shell
        let integration = ShellIntegrationLaunch(
            argv: argv, on: launch.facts, thisMac: launch.environment, appBin: launch.appBin)
        return TerminalRunRequest(
            argv: integration.argv, cwd: cwd, environment: integration.environment, keep: true,
            restartShell: argv == launch.shell ? integration.argv : launch.shell)
    }

    private static func finished(
        _ request: TerminalRunRequest, environment: [String: String]?, explicitCWD: Bool, in panes: ServerPanes,
        _ launch: PaneRunPlan.Launch, _ token: (Int) -> Int
    ) -> TerminalRunRequest {
        var request = request
        request.labels[ServerLabel.pane] = String(token(PaneRunPlan.freeToken(in: panes)))
        request.environment.merge(environment ?? [:]) { $1 }
        request.environment[PaneRunPlan.navSocketKey] = launch.environment[PaneRunPlan.navSocketKey]
        request.environment[ControlEndpoint.environmentKey] = launch.controlSocket
        request.environment[PaneRunPlan.paneTokenKey] = request.labels[ServerLabel.pane]
        if !explicitCWD, let cwd = request.cwd, !FileManager.default.fileExists(atPath: cwd) {
            request.cwd = PaneRunPlan.workspaceFolder(request.labels[ServerLabel.workspace], in: panes.shown) ?? cwd
        }
        return request
    }
}
