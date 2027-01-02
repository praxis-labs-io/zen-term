import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import ZenTermCore

// What `zen pane run` asks this machine's server to start: the program in a login shell as the app starts a pane, and
// the labels an app places it by, beside the pane it names or the caller's.
struct PaneRunPlan {
    enum Placement: Equatable {
        case float
        case tab
        case split(PaneDirection)
    }

    struct Options {
        var command: String
        var name: String?
        var task: String?
        var split: PaneDirection?
        // True opens a float, false a tab, nil a float only from an agent's pane.
        var float: Bool?
        var cwd: String?
        var keep = false
        var outliveParent = false
        var replace = false
        // The added machine to run on, by this server's name for it. Nil: this machine.
        var machine: String?
    }

    // What the pane starts with on this machine: its shell, its integration and zen's own environment and folder.
    struct Launch {
        var shell: [String]
        var facts: MachineFacts
        var environment: [String: String]
        var appBin: String?
        var folder: String
        // The app's control socket zen reached, which a pane's own `zen` reaches the app by.
        var controlSocket: String?
        // The added machine it runs on, by this server's name for it. Nil: this machine.
        var machine: String?

        // Another machine's own shell and integration, in its home, with none of this machine's variables.
        static func on(_ machine: ServerMachine) -> Launch {
            let facts = MachineFacts(reported: machine.facts)
            return Launch(
                shell: facts.shellArgv, facts: facts, environment: [:], appBin: nil, folder: facts.home ?? "",
                machine: machine.name)
        }
    }

    let request: TerminalRunRequest
    let placement: Placement
    // The caller's pane of the same name, which `--replace` ends before the run.
    let replacing: ServerTerminal?
    // False when the run's machine has no folder to open a workspace at, so it runs unshown.
    var placed = true

    // The token that names the pane: the one an app placed it under, else its label's. A terminal on another machine
    // is named only by its address until an app here places it.
    func token(placedAs placed: Int?) -> Int? {
        placed ?? (request.on == nil ? request.labels[ServerLabel.pane].flatMap(Int.init) : nil)
    }

    static let navSocketKey = "ZEN_SOCK"
    static let paneTokenKey = "ZEN_PANE"

    // `token` takes the next free token and answers the one the run takes, so concurrent runs never share one.
    static func make(
        _ options: Options, target address: ControlAddress.Pane?, in panes: ServerPanes, launch: Launch,
        workspaces: [LayoutDocument.Workspace] = [], token: (Int) -> Int = { $0 }
    ) throws(ZenFailure) -> PaneRunPlan {
        var options = options
        options.name = options.name.map(DisplayName.singleLine)
        if let task = options.task, ZenEnvelope.carriesTag(task) {
            throw ServerLayout.failure(
                .badRequest, "A task cannot contain a <zen or </zen tag, which marks who sent a message.")
        }
        if let machine = launch.machine {
            return try made(options, on: machine, beside: address, in: panes, launch: launch, workspaces: workspaces)
        }
        let caller = panes.live.callerTerminal
        let target = try target(address, split: options.split != nil, in: panes)
        let replacing = try replaced(options, by: caller, in: panes)
        if let replacing, options.split != nil, replacing.address == target?.address {
            throw ServerLayout.failure(
                .badRequest,
                "--replace closes pane \(argument(of: replacing, in: panes)), so the run cannot split it. "
                    + "Leave out --pane or --split.")
        }
        let placement = try placement(options, caller: caller, target: target, in: panes)
        var request = launched(options, beside: target, caller: caller, launch: launch)
        request.labels = try labels(placement, options, beside: target, caller: caller, in: panes)
        request.labels[ServerLabel.pane] = String(token(freeToken(in: panes)))
        if options.keep { request.labels[ServerLabel.kept] = "true" }
        if placement != .tab, let shown = shownTab(request.labels[ServerLabel.tab], in: panes.shown) {
            request.environment.merge(shown.environment ?? [:]) { $1 }
        }
        request.environment[navSocketKey] = launch.environment[navSocketKey]
        request.environment[ControlEndpoint.environmentKey] = launch.controlSocket
        request.environment[paneTokenKey] = request.labels[ServerLabel.pane]
        if options.cwd == nil, let cwd = request.cwd, !FileManager.default.fileExists(atPath: cwd) {
            request.cwd = workspaceFolder(request.labels[ServerLabel.workspace], in: panes.shown) ?? cwd
        }
        if let caller { request.setParent(caller.address) }
        request.outlivesParent = options.outliveParent
        request.task = options.task
        return PaneRunPlan(request: request, placement: placement, replacing: replacing)
    }

    // No token, since a token minted here may be a live pane's there.
    private static func made(
        _ options: Options, on machine: String, beside address: ControlAddress.Pane?, in panes: ServerPanes,
        launch: Launch, workspaces: [LayoutDocument.Workspace]
    ) throws(ZenFailure) -> PaneRunPlan {
        if options.split != nil || address != nil {
            throw ServerLayout.failure(
                .badRequest,
                "A pane on another machine opens beside its parent or in a tab there, so zen pane run takes "
                    + "--machine or \(options.split != nil ? "--split" : "--pane"), not both.")
        }
        let caller = panes.live.callerTerminal
        let replacing = try replaced(options, by: caller, in: panes)
        var placement = try placement(options, caller: caller, target: caller, in: panes)
        if placement == .float, options.float == nil, caller?.labels[ServerLabel.tab] == nil { placement = .tab }
        let folder = try folder(options.cwd, on: machine, home: launch.facts.home, caller: caller, among: workspaces)
        var request = launched(options, beside: nil, caller: caller, launch: launch)
        request.cwd = folder
        request.on = machine
        if placement == .float {
            request.labels = try labels(.float, options, beside: caller, caller: nil, in: panes)
        } else if let workspace = holding(folder, among: workspaces) {
            request.labels[ServerLabel.place] = "tab"
            request.labels[ServerLabel.tab] = UUID().uuidString
            request.labels[ServerLabel.workspace] = workspace.key.uuidString
        } else if folder != nil {
            request.labels[ServerLabel.place] = "workspace"
            request.labels[ServerLabel.tab] = UUID().uuidString
            request.labels[ServerLabel.workspace] = UUID().uuidString
            request.labels[ServerLabel.openedFrom] = caller.flatMap(panes.workspace(of:))
        }
        request.labels[ServerLabel.name] = options.name
        if let core = panes.live.core {
            request.labels[ServerLabel.parent] = caller.map { "\(core)/\($0.address)" }
            request.labels[ServerLabel.startedBy] = core
        }
        if options.outliveParent { request.labels[ServerLabel.outlivesParent] = "true" }
        if options.keep { request.labels[ServerLabel.kept] = "true" }
        if let caller { request.setParent(caller.address) }
        request.outlivesParent = options.outliveParent
        request.task = options.task
        let placed = request.labels[ServerLabel.place] != nil
        return PaneRunPlan(request: request, placement: placement, replacing: replacing, placed: placed)
    }

    // `--cwd` names a folder there, absolute or under `~`. Without it, the caller's folder when a workspace there
    // holds it, since the same path then names the same project, else that machine's home.
    static func folder(
        _ cwd: String?, on machine: String, home: String?, caller: ServerTerminal?,
        among workspaces: [LayoutDocument.Workspace]
    ) throws(ZenFailure) -> String? {
        guard let cwd else {
            let here = caller.map(folder(of:))
            return here.flatMap { holding($0, among: workspaces) == nil ? nil : $0 } ?? home
        }
        if cwd.hasPrefix("/") { return URL(fileURLWithPath: cwd).standardizedFileURL.path }
        guard cwd == "~" || cwd.hasPrefix("~/") else {
            throw ServerLayout.failure(
                .badRequest, "--cwd names a folder on \(machine), so it starts with / or ~/.")
        }
        guard let home else {
            throw ServerLayout.failure(
                .badRequest, "\(machine) reports no home folder, so --cwd needs a path that starts with /.")
        }
        return URL(fileURLWithPath: home + cwd.dropFirst()).standardizedFileURL.path
    }

    private static func holding(_ folder: String?, among workspaces: [LayoutDocument.Workspace])
        -> LayoutDocument.Workspace?
    {
        guard let folder else { return nil }
        let components = URL(fileURLWithPath: folder).standardizedFileURL.pathComponents
        let held = workspaces.map { ($0, URL(fileURLWithPath: $0.folder).standardizedFileURL.pathComponents) }
            .filter { components.starts(with: $0.1) }
        return held.max { $0.1.count < $1.1.count }?.0
    }

    private static func target(_ address: ControlAddress.Pane?, split: Bool, in panes: ServerPanes)
        throws(ZenFailure) -> ServerTerminal?
    {
        guard address != nil || panes.live.caller != nil else {
            guard !split else {
                throw ServerLayout.failure(
                    .badRequest, "Name the pane to split with --pane: outside a pane, zen has no pane of its own.")
            }
            return nil
        }
        let target = try panes.live.pane(address)
        if let machine = TerminalAddress.machine(of: target.address) {
            throw ServerLayout.failure(
                .badRequest,
                "Pane \(target.address) runs on \(machine), and zen pane run starts its pane on this machine. "
                    + "Pass --machine \(machine) to start it there.")
        }
        return target
    }

    private static func replaced(_ options: Options, by caller: ServerTerminal?, in panes: ServerPanes)
        throws(ZenFailure) -> ServerTerminal?
    {
        guard let name = options.name else { return nil }
        let named = panes.live.terminals.first { terminal in
            terminal.labels[ServerLabel.name] == name
                && (caller.map { panes.live.isChild(terminal, of: $0) } ?? (terminal.labels[ServerLabel.parent] == nil))
        }
        guard let named else { return nil }
        guard options.replace else {
            throw ServerLayout.failure(
                .refused,
                "Pane \(argument(of: named, in: panes)) is already named \(name). "
                    + "Add --replace to close it and start this one in its place.")
        }
        return named
    }

    // A float opens from an agent's row in the Agents list, which lists only its own window's panes, and closes when
    // that agent exits.
    static func placement(
        _ options: Options, caller: ServerTerminal?, target: ServerTerminal?, in panes: ServerPanes
    ) throws(ZenFailure) -> Placement {
        if let direction = options.split {
            if let float = options.float {
                throw ServerLayout.failure(
                    .badRequest, "zen pane run takes --split or \(float ? "--float" : "--tab"), not both.")
            }
            if options.cwd != nil {
                throw ServerLayout.failure(.badRequest, "zen pane run takes --cwd or --split, not both.")
            }
            return .split(direction)
        }
        if options.float == true, options.outliveParent {
            throw ServerLayout.failure(
                .badRequest, "A float closes with its tab, so a pane that outlives its parent opens a tab.")
        }
        let acrossWindows = isAcrossWindows(caller, target, shown: panes.shown)
        switch options.float {
        case false?:
            return .tab
        case true?:
            guard let caller, hasAgent(atOrAbove: caller, in: panes) else {
                throw ServerLayout.failure(
                    .refused,
                    "A float opens only from an agent's pane, or a pane an agent started, so the Agents list "
                        + "can show it.")
            }
            if acrossWindows, let target {
                throw ServerLayout.failure(
                    .refused,
                    "Pane \(argument(of: target, in: panes)) is in another window, and a float opens only in its "
                        + "agent's window. Leave out --float to open a tab there.")
            }
            return .float
        case nil:
            let fromAgent = caller.map { panes.listing($0).agent != nil } ?? false
            return fromAgent && !options.outliveParent && !acrossWindows ? .float : .tab
        }
    }

    private static func hasAgent(atOrAbove terminal: ServerTerminal, in panes: ServerPanes) -> Bool {
        var seen: Set<String> = []
        var current: ServerTerminal? = terminal
        while let pane = current, seen.insert(pane.address).inserted {
            if panes.listing(pane).agent != nil { return true }
            current = ServerListing.parent(of: pane, in: panes.live)
        }
        return false
    }

    private static func isAcrossWindows(_ caller: ServerTerminal?, _ target: ServerTerminal?, shown: ViewResult?)
        -> Bool
    {
        guard let caller, let target, let shown,
            let callerWindow = window(of: caller.address, in: shown),
            let targetWindow = window(of: target.address, in: shown)
        else { return false }
        return callerWindow != targetWindow
    }

    private static func window(of address: String, in shown: ViewResult) -> String? {
        shown.windows.first { window in
            window.workspaces.contains { $0.tabs.contains { $0.panes.contains { $0.address == address } } }
        }?.id
    }

    private static func launched(
        _ options: Options, beside target: ServerTerminal?, caller: ServerTerminal?, launch: Launch
    ) -> TerminalRunRequest {
        let script = PaneLaunchScript.argv(
            running: options.command, in: launch.shell, closesOnExit: !options.keep, marksExit: true,
            onMac: launch.facts.isMac())
        let integration = shellIntegrationLaunch(
            argv: script, on: launch.facts, thisMachine: launch.machine == nil ? launch.environment : nil,
            appBin: launch.appBin)
        let besideCaller = target == nil || target?.address == caller?.address
        let cwd = options.cwd ?? (besideCaller ? launch.folder : target.map(folder(of:)))
        return TerminalRunRequest(
            argv: integration.argv, cwd: cwd, environment: integration.environment, keep: options.keep,
            restartShell: options.keep ? launch.shell : nil)
    }

    static func folder(of terminal: ServerTerminal) -> String {
        terminal.foreground.flatMap { $0.cwd.isEmpty ? nil : $0.cwd } ?? terminal.cwd
    }

    private static func labels(
        _ placement: Placement, _ options: Options, beside target: ServerTerminal?, caller: ServerTerminal?,
        in panes: ServerPanes
    ) throws(ZenFailure) -> [String: String] {
        var labels: [String: String] = [:]
        labels[ServerLabel.workspace] = target.flatMap(panes.workspace(of:)) ?? activeWorkspace(in: panes.shown)
        switch placement {
        case .tab:
            labels[ServerLabel.place] = "tab"
            labels[ServerLabel.tab] = UUID().uuidString
        case .float, .split:
            guard let target, let tab = target.labels[ServerLabel.tab] else {
                let named = target.map { "Pane \(argument(of: $0, in: panes))" } ?? "That pane"
                throw ServerLayout.failure(.notFound, "\(named) is in no tab, so nothing can open beside it.")
            }
            labels[ServerLabel.tab] = tab
            if case .split(let direction) = placement {
                labels[ServerLabel.place] = "\(direction.rawValue):\(target.address)"
            } else {
                labels[ServerLabel.place] = "float"
            }
        }
        labels[ServerLabel.name] = options.name
        labels[ServerLabel.parent] = caller?.address
        if options.outliveParent { labels[ServerLabel.outlivesParent] = "true" }
        return labels
    }

    static func shownTab(_ key: String?, in shown: ViewResult?) -> ViewResult.Tab? {
        shown?.windows.lazy.flatMap { $0.workspaces.flatMap(\.tabs) }.first { $0.key.uuidString == key }
    }

    // A folder inside a removed worktree is gone, so the pane starts where the worktree's workspace came from.
    static func workspaceFolder(_ key: String?, in shown: ViewResult?) -> String? {
        let workspace = shown?.windows.lazy.flatMap(\.workspaces).first { $0.key.uuidString == key }
        return workspace.map { $0.worktree?.parent ?? $0.folder }
    }

    static func activeWorkspace(in shown: ViewResult?) -> String? {
        guard let shown else { return nil }
        let window = shown.windows.first(where: \.key) ?? shown.windows.first
        return window?.workspaces.first(where: \.active)?.key.uuidString
    }

    // The adopting app takes the token its terminal's label carries, so the pane's `$ZEN_PANE` names it from the start.
    static func freeToken(in panes: ServerPanes) -> Int {
        let labeled = panes.terminals.compactMap { PaneListing.token(of: $0, startedOn: panes.live.core) }
        let shown =
            panes.shown?.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap { $0.panes } } }
            .compactMap(\.token) ?? []
        return (labeled + shown).max().map { $0 + 1 } ?? 1
    }

    private static func argument(of terminal: ServerTerminal, in panes: ServerPanes) -> String {
        panes.listing(terminal).argument
    }
}
