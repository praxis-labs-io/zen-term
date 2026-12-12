import ControlProtocol
import Foundation
import ServerKit

extension ServerPaneVerbs {
    // Where an opened pane landed, as `zen list` shows it once it is placed, and whether `--focus` found no app.
    struct Opened {
        let token: Int?
        // The terminal's address, kept for one on another machine, whose token only an app here knows.
        let address: String?
        let tab: String
        let window: String?
        let workspace: ListResult.Workspace?
        let unshown: Bool

        struct Printed: Encodable {
            let tab: String?
            let pane: Int?
            let address: String?
        }

        func printed(withTab: Bool) -> Printed {
            Printed(tab: withTab ? tab : nil, pane: token, address: address)
        }
    }

    func split(
        _ direction: PaneDirection, running command: String?, beside address: ControlAddress.Pane?, focus: Bool,
        launch: @escaping (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Opened {
        try await server.call { connection in
            let plan = try await planned(on: connection, launch: launch) { panes, launched, token in
                try PaneOpenPlan.split(
                    direction, running: command, beside: address, in: panes, launch: launched, token: token)
            }
            if let app, let beside = plan.besidePane {
                _ = try app.send(
                    .paneCanSplit, ControlArgs(pane: .name(beside), dir: direction), expecting: NoPayload.self)
            }
            return try await open(plan, focus: focus, on: connection)
        }
    }

    // `workspace` is an address as `zen tab new --workspace` takes it, nil for the caller's workspace. `cwd` is a
    // folder on the workspace's machine.
    func newTab(
        running command: String?, in workspace: String?, cwd: String?, focus: Bool,
        launch: @escaping (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Opened {
        try await server.call { connection in
            let into = try await tabWorkspace(workspace, on: connection)
            var cwd = cwd
            if into.machine == nil, let asked = cwd {
                do {
                    cwd = try CommandPath.folder(asked)
                } catch {
                    throw ZenFailure(exitCode: ZenFailure.usageCode, message: "\(error)")
                }
            }
            let plan = try await planned(on: connection, launch: launch) { panes, launched, token in
                try PaneOpenPlan.tab(
                    running: command, in: into, cwd: cwd, panes: panes, launch: launched, token: token)
            }
            return try await open(plan, focus: focus, on: connection)
        }
    }

    func newWorkspace(
        at folder: String?, title: String?, focus: Bool, launch: @escaping (ServerMachineFacts?) -> PaneRunPlan.Launch
    ) async throws(ZenFailure) -> Opened {
        try await server.call { connection in
            let plan = try await planned(on: connection, launch: launch) { panes, launched, token in
                PaneOpenPlan.workspace(at: folder, title: title, panes: panes, launch: launched, token: token)
            }
            return try await open(plan, focus: focus, on: connection)
        }
    }

    private func planned(
        on connection: ServerConnection, launch: (ServerMachineFacts?) -> PaneRunPlan.Launch,
        _ make: (ServerPanes, PaneRunPlan.Launch, @escaping (Int) -> Int) throws -> PaneOpenPlan
    ) async throws -> PaneOpenPlan {
        var panes = try await ServerPanes.read(connection, caller: server.caller, shown: shown)
        if app == nil {
            panes = ServerPanes(
                terminals: panes.terminals, live: try await ServerLayout.read(connection, caller: server.caller),
                shown: nil)
        }
        var launched = launch(connection.facts)
        launched.controlSocket = app?.path
        return try RunTokens.reserving(core: connection.coreID) { token in try make(panes, launched, token) }
    }

    // An app shows the pane at once, and its refusal ends the terminal, so nothing runs that no pane shows.
    private func open(_ plan: PaneOpenPlan, focus: Bool, on connection: ServerConnection) async throws -> Opened {
        let address = try await connection.started(plan.request).terminal.address
        var token = plan.token
        do {
            if let placed = try await placed(address, focus: focus, on: connection) { token = placed }
        } catch {
            _ = try? await connection.kill(address, caller: server.caller, byUser: false)
            throw error
        }
        do {
            return try await listed(address, plan, token: token, focus: focus, on: connection)
        } catch  where app == nil {
            _ = try? await connection.kill(address, caller: server.caller, byUser: false)
            throw error
        }
    }

    // An app already shows the pane, so a failed listing leaves it running. With none, nothing shows it yet.
    private func listed(
        _ address: String, _ plan: PaneOpenPlan, token: Int?, focus: Bool, on connection: ServerConnection
    ) async throws -> Opened {
        let printed = plan.request.on != nil || token == nil ? address : nil
        let view = freshlyShown()
        let layout = try await ServerLayout.read(connection, caller: server.caller, documents: view == nil)
        for window in ServerListing.list(layout, view: view).windows {
            for workspace in window.workspaces {
                guard let tab = workspace.tabs.first(where: { $0.panes.contains { $0.address == address } }) else {
                    continue
                }
                return Opened(
                    token: token, address: printed, tab: tab.id, window: window.id, workspace: workspace,
                    unshown: focus && app == nil)
            }
        }
        return Opened(
            token: token, address: printed, tab: plan.tab, window: nil, workspace: nil, unshown: focus && app == nil)
    }

    // The app's view names the workspace while it answers, opening a configured one that is closed. With no app, the layout documents name it, else the labels of a
    // workspace zen made that no document holds yet.
    private func tabWorkspace(_ address: String?, on connection: ServerConnection) async throws
        -> PaneOpenPlan.Workspace
    {
        var callerLabels: [String: String] = [:]
        if let caller = server.caller { callerLabels = try await connection.terminal(caller).labels }
        let callerTab = callerLabels[ServerLabel.tab]
        guard let app else {
            guard address != nil || server.caller != nil else {
                throw ServerLayout.failure(
                    .badRequest, "Name the workspace with --workspace: outside a pane, zen has no workspace of its own."
                )
            }
            let layout = try await ServerLayout.read(connection, caller: server.caller)
            let made: String?
            if let address {
                made = try layout.madeWorkspace(address)
                if made != nil, !layout.workspaces(named: address).isEmpty {
                    throw ServerLayout.failure(.ambiguous, "\(address) names more than one workspace.")
                }
            } else {
                made = (try? layout.workspace(nil)) == nil ? callerLabels[ServerLabel.workspace] : nil
            }
            if let made {
                return PaneOpenPlan.Workspace(
                    key: made, machine: nil, environment: nil, holdsCaller: made == callerLabels[ServerLabel.workspace])
            }
            let place = try layout.workspace(address)
            return PaneOpenPlan.Workspace(
                key: place.workspace.key.uuidString, machine: place.machine, environment: nil,
                holdsCaller: address == nil || place.workspace.key.uuidString == callerLabels[ServerLabel.workspace]
                    || place.workspace.tabs.contains { $0.key.uuidString == callerTab })
        }
        let opened = try address.map {
            try app.send(.workspaceOpen, ControlArgs(workspace: $0), expecting: WorkspaceResult.self).workspace
        }
        let view = try app.send(.view, expecting: ViewResult.self)
        let workspaces = view.windows.flatMap(\.workspaces)
        let holdingCaller = workspaces.first { $0.tabs.contains { $0.key.uuidString == callerTab } }
        let found: ViewResult.Workspace?
        if let opened {
            let tabs = opened.tabs.map(\.id)
            found = workspaces.first { $0.tabs.map(\.id) == tabs }
        } else {
            let key = view.windows.first(where: \.key) ?? view.windows.first
            found = holdingCaller ?? key?.workspaces.first(where: \.active)
        }
        guard let found else { throw ServerLayout.failure(.notFound, "No workspace is open.") }
        return PaneOpenPlan.Workspace(
            key: found.key.uuidString, machine: found.machine,
            environment: found.tabs.lazy.compactMap(\.environment).first,
            holdsCaller: holdingCaller?.key == found.key)
    }
}
