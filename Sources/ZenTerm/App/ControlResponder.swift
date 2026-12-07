import ControlProtocol
import Foundation
import TabKit

@MainActor
struct ControlResponder {
    let windows: () -> [WindowController]
    let keyWindow: () -> WindowController?
    var bringForward: (WindowController) -> Void = { _ in }
    var isInFront: (WindowController) -> Bool = { _ in false }
    var loadWorkspaces: (@escaping ([Workspace]) -> Void) -> Void = { ConfigLoader.loadWorkspaces(completion: $0) }
    var worktreeRemovals = WorktreeRemovalTracker()
    var runAction: (KeyInterceptor.ReservedChord) -> Void = { _ in }
    var paneWaits = PaneWaits()
    var paneDrafts = PaneDrafts()
    var launchedPaneExits = LaunchedPaneExits()
    var keepAwake: KeepAwake?
    var interruptGroup: (pid_t) -> Bool = ControlResponder.interrupt(group:)

    func respond(
        to request: ControlRequest, hangup: ControlHangup = ControlHangup(), reply: @escaping (ControlReply) -> Void
    ) {
        respellingWorkspaceFolder(of: request) { dispatch($0, hangup: hangup, reply: reply) }
    }

    private func dispatch(_ request: ControlRequest, hangup: ControlHangup, reply: @escaping (ControlReply) -> Void) {
        switch request.cmd {
        case .hello: reply(.success(HelloResult(app: AppVersion.current)))
        case .list: reply(.success(ListResult(windows: windows().map { $0.listing() })))
        case .workspaceOpen: openWorkspace(request, reply: reply)
        case .workspaceNew: reply(newWorkspace(request))
        case .workspaceSwitch: reply(switchWorkspace(request))
        case .workspaceRename: reply(renameWorkspace(request))
        case .workspaceClose: reply(closeWorkspace(request))
        case .tabNew: reply(newTab(request))
        case .tabSelect: reply(selectTab(request))
        case .tabRename: reply(renameTab(request))
        case .tabClose: reply(closeTab(request))
        case .paneSplit: reply(splitPane(request))
        case .paneFocus: reply(focusPane(request))
        case .paneClose: reply(closePane(request))
        case .paneSend: sendToPane(request, hangup: hangup, reply: Self.reportingCappedTimeout(of: request, reply))
        case .paneKeys: reply(pressKeys(request))
        case .paneInterrupt: reply(interruptPane(request))
        case .paneRead: reply(readPane(request))
        case .paneRun: runInPane(request, hangup: hangup, reply: Self.reportingCappedTimeout(of: request, reply))
        case .paneGet: reply(getPane(request))
        case .paneWait: waitOnPane(request, hangup: hangup, reply: Self.reportingCappedTimeout(of: request, reply))
        case .worktreeList: listWorktrees(request, reply: reply)
        case .worktreeCreate: createWorktree(request, reply: reply)
        case .worktreeRemove: removeWorktree(request, reply: reply)
        case .action: reply(performAction(request))
        case .awakeOn: reply(holdAwake(request))
        case .awakeOff: reply(endAwake(request))
        case .awakeStatus: reply(awakeStatus(request))
        case .sshAskpass: askLogin(request, hangup: hangup, reply: reply)
        }
    }

    func locate(pane token: Int) -> (window: WindowController, tab: TabID, pane: PaneHandle)? {
        for window in windows() {
            if let (tab, pane) = window.pane(token: token) { return (window, tab, pane) }
        }
        return nil
    }

    func locate(paneNamed name: String) -> [(window: WindowController, tab: TabID, pane: PaneHandle)] {
        windows().flatMap { window in window.panes(named: name).map { (window, $0.tab, $0.pane) } }
    }

    func locate(paneNamed name: String, startedBy parent: Int?) -> (
        window: WindowController, tab: TabID, pane: PaneHandle
    )? {
        locate(paneNamed: name).first { $0.pane.record.parent == parent }
    }

    private func openWorkspace(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let address = request.args.workspace else {
            return reply(.failure(ControlError(.badRequest, "workspace.open needs a workspace.")))
        }
        switch findOpenWorkspace(address) {
        case .success(let place): return reply(.success(present(place, focus: request.args.focus)))
        case .failure(let error) where error.code != .notFound: return reply(.failure(error))
        case .failure(let error):
            if case .host(let alias) = ControlAddress.Workspace(address) {
                return reply(showConnect(alias, unconnected: error, for: request))
            }
        }
        loadWorkspaces { entries in
            reply(openConfigured(address, from: entries, for: request))
        }
    }

    private func showConnect(_ alias: String, unconnected: ControlError, for request: ControlRequest) -> ControlReply {
        guard GeneralConfig.current.sshHostAliases.contains(alias) else { return .failure(unconnected) }
        let address = ControlAddress.hostPrefix + alias
        guard request.args.focus == true else {
            return .failure(
                ControlError(.refused, "\(address) is not connected. Add --focus to show its Connect screen."))
        }
        guard let window = callerWindow(request) else {
            return .failure(ControlError(.notFound, "No ZenTerm window is open."))
        }
        window.activate(SSHHostID(alias: alias))
        raise(window)
        return .success(WorkspaceResult(window: ControlAddress.window(window.windowID), workspace: nil, connect: alias))
    }

    private func openConfigured(_ address: String, from entries: [Workspace], for request: ControlRequest)
        -> ControlReply
    {
        if case .success(let place) = findOpenWorkspace(address) {
            return .success(present(place, focus: request.args.focus))
        }
        let matches = entries.filter { Self.names($0, address) }
        guard matches.count < 2 else {
            return .failure(ControlError(.ambiguous, "\(address) names \(matches.count) configured workspaces."))
        }
        guard let entry = matches.first else {
            return .failure(ControlError(.notFound, "No workspace is open or configured at \(address)."))
        }
        if let open = openPlace(of: entry) { return .success(present(open, focus: request.args.focus)) }
        return caller(request).map { context in
            let place = WorkspacePlace(window: context.window, id: context.window.openConfiguredWorkspace(entry))
            return present(place, focus: request.args.focus)
        }
    }

    // A rename moves an open workspace off its config title, and its folder still identifies it.
    private func openPlace(of entry: Workspace) -> WorkspacePlace? {
        for window in windows() {
            if let id = window.configuredWorkspaceID(at: entry.path) { return WorkspacePlace(window: window, id: id) }
        }
        return nil
    }

    static func names(_ entry: Workspace, _ address: String) -> Bool {
        switch ControlAddress.Workspace(address) {
        case .folder(let path): return entry.path.standardizedFileURL.path == Self.standardized(path)
        case .host: return false
        case .title(let title): return entry.title == title
        }
    }

    static func standardized(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

    private func newWorkspace(_ request: ControlRequest) -> ControlReply {
        let folder: URL
        switch request.args.path {
        case nil: folder = ShellLaunch.defaultCWD
        case let path? where path.hasPrefix("/"): folder = URL(fileURLWithPath: path, isDirectory: true)
        case let path?: return .failure(ControlError(.badRequest, "\(path) is not an absolute path."))
        }
        return caller(request).map { context in
            let id = context.window.openUnconfiguredWorkspace(
                at: folder,
                named: request.args.title.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .flatMap { $0.isEmpty ? nil : $0 })
            return present(WorkspacePlace(window: context.window, id: id), focus: request.args.focus)
        }
    }

    private func switchWorkspace(_ request: ControlRequest) -> ControlReply {
        workspace(request.args.workspace, for: request).map { place in
            place.window.activateWorkspace(place.id)
            raise(place.window)
            return NoPayload()
        }
    }

    private func renameWorkspace(_ request: ControlRequest) -> ControlReply {
        guard let title = request.args.title else {
            return .failure(ControlError(.badRequest, "workspace.rename needs a title. An empty one clears it."))
        }
        return workspace(request.args.workspace, for: request).flatMap { place in
            if let host = place.window.host(of: place.id) {
                return .failure(
                    ControlError(
                        .refused,
                        "\(ControlAddress.hostPrefix + host.alias) is named by its host. Rename it in Settings."))
            }
            guard place.window.renameWorkspace(place.id, to: title) else {
                return .failure(ControlError(.notFound, "That workspace is gone."))
            }
            return .success(NoPayload())
        }
    }

    private func closeWorkspace(_ request: ControlRequest) -> ControlReply {
        workspace(request.args.workspace, for: request).flatMap { place in
            guard let stakes = place.window.closeStakes(workspace: place.id),
                let name = place.window.listing(of: place.id)?.title
            else { return .failure(ControlError(.notFound, "That workspace is gone.")) }
            if stakes.needsForce, request.args.force != true {
                return .failure(Self.refusal(closing: "workspace \(name)", stakes))
            }
            place.window.removeWorkspace(place.id)
            return .success(NoPayload())
        }
    }

    private func newTab(_ request: ControlRequest) -> ControlReply {
        if let cwd = request.args.cwd, !cwd.hasPrefix("/") {
            return .failure(ControlError(.badRequest, "\(cwd) is not an absolute path."))
        }
        return workspace(request.args.workspace, for: request).flatMap { place in
            let cwd =
                request.args.cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? callerCWD(in: place, for: request)
            let command = request.args.cmd.flatMap { $0.isEmpty ? nil : PaneProgram(command: $0) }
            return openTab(
                in: place, cwd: cwd, explicitCWD: request.args.cwd != nil, running: command,
                focus: request.args.focus == true
            ).map { $0 as any ControlPayload }
        }
    }

    func openTab(in place: WorkspacePlace, cwd: URL?, explicitCWD: Bool, running command: PaneProgram?, focus: Bool)
        -> Result<TabResult, ControlError>
    {
        if let host = place.window.host(of: place.id), command != nil || explicitCWD {
            return .failure(
                ControlError(
                    .refused,
                    "A tab on \(ControlAddress.hostPrefix + host.alias) takes no cmd or cwd. "
                        + "It starts the host's login shell."))
        }
        let inherited = explicitCWD ? cwd : place.window.outsideRemovedWorktree(cwd, in: place.id)
        let cwd = inherited ?? ShellLaunch.newSessionCWD(focused: place.window.sessionCWD(of: place.id))
        guard let tab = place.window.openTab(in: place.id, cwd: cwd, command: command),
            let pane = place.window.firstPaneToken(of: tab)
        else { return .failure(ControlError(.failed, "The tab could not be opened.")) }
        if focus {
            place.window.selectTab(tab)
            raise(place.window)
        }
        return .success(TabResult(tab: ControlAddress.tab(window: place.window.windowID, tab: tab.raw), pane: pane))
    }

    private func selectTab(_ request: ControlRequest) -> ControlReply {
        tab(request.args.tab, for: request).map { place in
            place.window.selectTab(place.id)
            raise(place.window)
            return NoPayload()
        }
    }

    private func renameTab(_ request: ControlRequest) -> ControlReply {
        guard let title = request.args.title else {
            return .failure(ControlError(.badRequest, "tab.rename needs a title. An empty one clears it."))
        }
        return tab(request.args.tab, for: request).map { place in
            place.window.renameTab(place.id, to: title)
            return NoPayload()
        }
    }

    private func closeTab(_ request: ControlRequest) -> ControlReply {
        tab(request.args.tab, for: request).flatMap { place in
            guard let stakes = place.window.closeStakes(tab: place.id) else {
                return .failure(ControlError(.notFound, "That tab is gone."))
            }
            if stakes.needsForce, request.args.force != true {
                let address = ControlAddress.tab(window: place.window.windowID, tab: place.id.raw)
                return .failure(Self.refusal(closing: "tab \(address)", stakes))
            }
            if stakes.login != nil { return Self.abandonLogin(holding: place.id, in: place.window) }
            place.window.removeTab(place.id)
            return .success(NoPayload())
        }
    }

    private func performAction(_ request: ControlRequest) -> ControlReply {
        guard let name = request.args.name else {
            return .failure(ControlError(.badRequest, "action needs the name of a keymap action."))
        }
        let actions = KeyInterceptor.ReservedChord.everyAction.filter { $0.surfaces.contains(.zen) }
        guard let action = KeyInterceptor.ReservedChord(token: name), actions.contains(action) else {
            let names = actions.map(\.actionToken).joined(separator: ", ")
            return .failure(ControlError(.notFound, "There is no action named \(name). The actions are \(names)."))
        }
        guard keyWindow() != nil else { return .failure(ControlError(.notFound, "No ZenTerm window is open.")) }
        runAction(action)
        return .success(NoPayload())
    }

    private func present(_ place: WorkspacePlace, focus: Bool?) -> any ControlPayload {
        if focus == true {
            place.window.activateWorkspace(place.id)
            raise(place.window)
        }
        guard let listing = place.window.listing(of: place.id) else { return NoPayload() }
        return WorkspaceResult(window: ControlAddress.window(place.window.windowID), workspace: listing)
    }

    func raise(_ window: WindowController) {
        guard !isInFront(window) else { return }
        bringForward(window)
    }

    static func refusal(closing name: String, _ stakes: CloseStakes) -> ControlError {
        var consequences: [String] = []
        if stakes.closesWindow { consequences.append("close the window") }
        switch stakes.closesOtherWindows {
        case 0: break
        case 1: consequences.append("close another window")
        default: consequences.append("close \(stakes.closesOtherWindows) other windows")
        }
        if stakes.isRunning { consequences.append(stopping(stakes.panes, stakes.floats)) }
        if let login = stakes.login {
            let tabs = login.tabs == 1 ? "tab" : "\(login.tabs) tabs"
            consequences.append("stop connecting to \(login.host) and close its \(tabs)")
        }
        return ControlError(
            .refused, "Closing \(name) would \(CloseWarning.list(consequences)).",
            details: ControlError.Details(
                panes: stakes.panes, floats: stakes.floats,
                closesWindow: stakes.closesWindow || stakes.closesOtherWindows > 0)
        )
    }

    static func abandonLogin(holding tab: TabID, in window: WindowController) -> ControlReply {
        if let workspace = window.workspaceID(of: tab) { window.removeWorkspace(workspace) }
        return .success(NoPayload())
    }

    static func stopping(_ panes: [ListResult.Pane], _ floats: [String]) -> String {
        let running = panes.map { $0.name ?? ($0.title.isEmpty ? "pane \($0.token)" : $0.title) } + floats
        return running.isEmpty ? "stop what it is running" : "stop \(CloseWarning.list(running))"
    }
}
