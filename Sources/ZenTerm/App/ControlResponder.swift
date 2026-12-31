import ControlProtocol
import Foundation
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit
import ZenTermCore

@MainActor
struct ControlResponder {
    let windows: () -> [WindowController]
    let keyWindow: () -> WindowController?
    var bringForward: (WindowController) -> Void = { _ in }
    var isInFront: (WindowController) -> Bool = { _ in false }
    var loadWorkspaces: (@escaping ([Workspace]) -> Void) -> Void = { ConfigLoader.loadWorkspaces(completion: $0) }
    var worktreeRemovals = WorktreeRemovalTracker()
    var runAction: (KeyAction) -> Void = { _ in }
    var shortcutKeymap: () -> [Chord: KeyAction] = { GeneralConfig.current.keymap }
    var machineLogins = MachineLogins()
    var terminalAddress: (TerminalSurface) -> String? = { _ in nil }
    var placeTerminal: (String, @escaping () -> Void) -> Void = { $1() }
    var pageWaits = PageResponder.Waits()

    func respond(
        to request: ControlRequest, hangup: ControlHangup = ControlHangup(), reply: @escaping (ControlReply) -> Void
    ) {
        switch admitted(request) {
        case .failure(let error): reply(.failure(error))
        case .success(let request):
            respellingWorkspaceFolder(of: request) { dispatch($0, hangup: hangup, reply: reply) }
        }
    }

    private func dispatch(_ request: ControlRequest, hangup: ControlHangup, reply: @escaping (ControlReply) -> Void) {
        if let error = localPageRefusal(request) { return reply(.failure(error)) }
        if let error = ambiguousPageTarget(request) { return reply(.failure(error)) }
        if let error = Self.unnamedClose(request) { return reply(.failure(error)) }
        switch request.cmd {
        case .view: reply(ViewResult.answer(request.args.pane, in: windows()))
        case .workspaceOpen: openWorkspace(request, reply: reply)
        case .workspaceSwitch: reply(switchWorkspace(request))
        case .workspaceRename: reply(renameWorkspace(request))
        case .workspaceMove: reply(moveWorkspace(request))
        case .workspaceClose: reply(closeWorkspace(request))
        case .tabSelect: reply(selectTab(request))
        case .tabRename: reply(renameTab(request))
        case .tabMove: reply(moveTab(request))
        case .tabClose: reply(closeTab(request))
        case .paneDrawer, .paneScratch: openAuxiliary(request, reply: reply)
        case .paneCanSplit: reply(checkSplit(request))
        case .paneFocus: reply(pages.focusPageIfAddressed(request) ?? focusPane(request))
        case .paneClose:
            if let closed = pages.closePageIfAddressed(request) {
                reply(closed)
            } else if request.caller?.terminal != nil {
                reply(.failure(ControlError(.notFound, "The page is closed.")))
            } else {
                reply(closePane(request))
            }
        case .panePlace: placePane(request, reply: reply)
        case .paneSnapshot: snapshotPane(request, reply: reply)
        case .paneResize: reply(resizePane(request))
        case .paneMove: movePane(request, reply: reply)
        case .paneArrange: reply(arrangePanes(request))
        case .paneDock: dockPane(request, reply: reply)
        case .pageOpen: openPage(request, reply: reply)
        case .pageNavigate: pages.navigatePage(request, reply: reply)
        case .pageRead: pages.readPage(request, reply: reply)
        case .pageEval: pages.evalPage(request, reply: reply)
        case .pageConsole: reply(pages.consolePage(request))
        case .pageWait: pages.waitPage(request, hangup: hangup, reply: reply)
        case .pageResize: pages.resizePage(request, reply: reply)
        case .worktreeOpen: openWorktree(request, reply: reply)
        case .worktreeClose: reply(closeWorktree(request))
        case .action: reply(performAction(request))
        case .shortcut: reply(lookupShortcut(request))
        case .sshAskpass: machineLogins.answer(request, hangup: hangup, reply: reply)
        }
    }

    func ambiguousPageTarget(_ request: ControlRequest) -> ControlError? {
        switch request.cmd {
        case .paneFocus, .paneClose, .paneSnapshot, .paneResize, .paneMove, .paneArrange, .pageNavigate, .pageRead,
            .pageEval, .pageConsole, .pageWait, .pageResize:
            guard case .name(let name)? = request.args.pane else { return nil }
            let machine = request.caller?.terminal.flatMap(TerminalAddress.machine(of:))
            let address = machine.flatMap { machine in name.contains("/") ? nil : "\(machine)/\(name)" } ?? name
            guard let addressed = locate(paneShowing: address), let named = pages.page(request.args.pane, for: request)
            else { return nil }
            return ControlError(
                .ambiguous,
                PaneAmbiguity.message(name, named: String(named.pane.token), addressed: String(addressed.pane.token)))
        default:
            return nil
        }
    }

    var pages: PageResponder {
        PageResponder(windows: windows, raise: { [self] in raise($0) }, localScope: localPageScope, waits: pageWaits)
    }

    func locate(pane token: Int) -> (window: WindowController, tab: TabID, pane: PaneHandle)? {
        for window in windows() {
            if let (tab, pane) = window.pane(token: token) { return (window, tab, pane) }
        }
        return nil
    }

    func locate(paneShowing address: String) -> (window: WindowController, tab: TabID, pane: PaneHandle)? {
        for window in windows() {
            if let (tab, pane) = window.pane(where: { $0.surface.flatMap(terminalAddress) == address }) {
                return (window, tab, pane)
            }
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
        case .failure: break
        }
        loadWorkspaces { entries in
            reply(openConfigured(address, from: entries, for: request))
        }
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
            let place = WorkspacePlace(
                window: context.window, id: context.window.workspacesCoordinator.openConfiguredWorkspace(entry))
            return present(place, focus: request.args.focus)
        }
    }

    // A rename moves an open workspace off its config title, and its folder still identifies it.
    func openPlace(of entry: Workspace) -> WorkspacePlace? {
        for window in windows() {
            if let id = window.configuredWorkspaceID(at: entry.path) { return WorkspacePlace(window: window, id: id) }
        }
        return nil
    }

    static func names(_ entry: Workspace, _ address: String) -> Bool {
        ControlAddress.Workspace(address).names(title: entry.title, folder: entry.path.path)
    }

    static func standardized(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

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
                return .failure(stakes.refusal(closing: "workspace \(name)"))
            }
            place.window.removeWorkspace(place.id, by: .agent)
            return .success(NoPayload())
        }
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
                return .failure(stakes.refusal(closing: "tab \(address)"))
            }
            place.window.removeTab(place.id, by: .agent)
            return .success(NoPayload())
        }
    }

    private func performAction(_ request: ControlRequest) -> ControlReply {
        guard let name = request.args.name else {
            return .failure(ControlError(.badRequest, "action needs the name of a keymap action."))
        }
        let actions = commandActions(floatIds: ToolFloatCatalog.all.map(\.id))
        guard let action = commandAction(token: name), actions.contains(action) else {
            let names = actions.map { $0.token() }.joined(separator: ", ")
            return .failure(ControlError(.notFound, "There is no action named \(name). The actions are \(names)."))
        }
        guard keyWindow() != nil || action == .command(.newWindow) else { return .failure(.noWindow) }
        if keyWindow()?.modal?.kind.ignoresFromZen(action) != true { runAction(action) }
        return .success(NoPayload())
    }

    func present(_ place: WorkspacePlace, focus: Bool?) -> any ControlPayload {
        if focus == true {
            place.window.activateWorkspace(place.id)
            raise(place.window)
        }
        guard let listing = place.window.listing(of: place.id) else { return NoPayload() }
        return WorkspaceResult(window: ControlAddress.window(place.window.windowID), workspace: .init(listing))
    }

    func raise(_ window: WindowController) {
        guard !isInFront(window) else { return }
        bringForward(window)
    }
}
