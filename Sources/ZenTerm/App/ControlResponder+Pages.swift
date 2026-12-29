import ControlProtocol
import Foundation
import PageKit
import PaneKit
import TabKit

extension ControlResponder {
    func openPage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let address = request.args.address, !address.trimmingCharacters(in: .whitespaces).isEmpty else {
            return reply(.failure(ControlError(.badRequest, "page.open needs an address.")))
        }
        let folder = request.caller?.cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let args = request.args
        if args.float == true, args.waitFor != nil {
            return reply(
                .failure(ControlError(.badRequest, "A page float waits for its URL with page.wait.")))
        }
        if args.float == true, args.outliveParent == true {
            return reply(
                .failure(
                    ControlError(
                        .badRequest,
                        "page.open takes float without outlive_parent: a page float closes with its tab and parent.")))
        }
        if args.float == true, args.dir != nil || args.newTab == true || args.width != nil || args.height != nil {
            return reply(
                .failure(
                    ControlError(
                        .badRequest,
                        "page.open takes float without dir, new_tab, width or height: a float covers its tab at "
                            + "the float's size.")))
        }
        if let refusal = Self.drawerRefusal(args) ?? Self.viewportRefusal(args) { return reply(.failure(refusal)) }
        let sizing: (axis: SplitAxis, size: PaneExtent)?
        switch Self.pageSize(request.args) {
        case .failure(let error): return reply(.failure(error))
        case .success(let size): sizing = size
        }
        let record = Self.pageRecord(for: request)
        let agentID = request.caller?.pane.flatMap(pageAgent)
        func launch(_ address: String) -> PageLaunch {
            PageLaunch(address: address, record: record, agentID: agentID)
        }
        let opened: Result<(WindowController, TabID, Int), ControlError>
        if request.args.float == true {
            opened = openOverTab(address, cwd: folder, for: request) { _, controller, address, folder in
                .success(controller.openFloatPage(launch(address), cwd: folder))
            }
        } else if let drawer = args.drawer {
            opened = openDrawerPage(address, at: DrawerEdge(drawer), cwd: folder, launch: launch, for: request)
        } else if request.args.newTab == true || request.args.dir == nil {
            opened = tabAnchor(request).flatMap { context in
                let workspace = context.window.runningWorkspaces().first { $0.id == context.workspace }
                let local = workspace?.machine == nil
                let cwd = local ? folder ?? workspace?.folder : workspace?.folder
                return Self.pageAddress(address, in: cwd, local: local).flatMap { address in
                    guard
                        let (tab, token) = context.window.openPageTab(
                            in: context.workspace, page: launch(address), cwd: cwd)
                    else { return .failure(ControlError(.refused, "No tab could open here.")) }
                    return .success((context.window, tab, token))
                }
            }
        } else {
            opened = splitAnchor(request).flatMap { anchor in
                if let held = anchor.heldIn {
                    return .failure(
                        ControlError(
                            .refused, "Pane \(anchor.token) is \(held), which a page can't split. Open it with --tab."))
                }
                if sizing != nil, anchor.window.controller(anchor.tab)?.isZoomed == true {
                    return .failure(
                        ControlError(
                            .refused, "Pane \(anchor.token)'s tab is in Focus Mode. Exit Focus Mode to resize."))
                }
                let tab = anchor.window.controller(anchor.tab)
                let local = tab?.machine().name == nil
                let targetFolder = anchor.cwd ?? tab?.sessionCWD
                let cwd = local ? folder ?? targetFolder : targetFolder
                return Self.pageAddress(address, in: cwd, local: local).flatMap { address in
                    guard
                        let token = anchor.window.openPage(
                            launch(address), beside: anchor.token, in: anchor.tab,
                            toward: request.args.dir == .down ? .down : .right, cwd: cwd)
                    else { return .failure(ControlError(.refused, "Pane \(anchor.token) has no room to split.")) }
                    return .success((anchor.window, anchor.tab, token))
                }
            }
        }
        switch opened {
        case .failure(let error): reply(.failure(error))
        case .success(let (window, tab, token)):
            if let viewport = args.viewport { pages.locate(page: token)?.page.viewport = viewport.fixedSize }
            if request.args.float == true || request.args.focus == true {
                window.focusPage(token, in: tab)
                raise(window)
            }
            let sized = sizing.map { sizePane(token, in: tab, of: window, axis: $0.axis, to: $0.size) }
            pages.answerSettled(token, waitingFor: request.args.waitFor, sized: sized, reply: reply)
        }
    }

    static func pageRecord(for request: ControlRequest) -> PaneRecord {
        PaneRecord(
            name: request.args.name.flatMap(DisplayName.shown), parent: request.caller?.pane,
            outlivesParent: request.args.outliveParent == true)
    }

    private static func pageAddress(_ address: String, in folder: URL?, local: Bool) -> Result<String, ControlError> {
        do {
            let url = try PageAddress.url(from: address, folder: folder, local: local, requiringFile: true)
            return .success(url.isFileURL ? url.absoluteString : address)
        } catch {
            return .failure(ControlError(.badRequest, error.message))
        }
    }

    // A width sizes a page split off to the right, and a height one split off below: the split it opens is the one
    // that size moves.
    private static func pageSize(_ args: ControlArgs) -> Result<(axis: SplitAxis, size: PaneExtent)?, ControlError> {
        paneSize(args, verb: "page.open").flatMap { sizing in
            guard let sizing else { return .success(nil) }
            let splits = args.newTab != true && args.dir == (sizing.0 == .vertical ? .right : .down)
            guard splits else {
                let (flag, dir) = sizing.0 == .vertical ? ("width", "right") : ("height", "down")
                return .failure(ControlError(.badRequest, "page.open takes a \(flag) only with dir \(dir)."))
            }
            return .success((sizing.0, sizing.1))
        }
    }

    private static func drawerRefusal(_ args: ControlArgs) -> ControlError? {
        guard args.drawer != nil,
            args.dir != nil || args.newTab == true || args.float == true || args.width != nil || args.height != nil
        else { return nil }
        return ControlError(
            .badRequest,
            "page.open takes drawer without dir, new_tab, float, width or height: a drawer keeps its edge's size.")
    }

    private static func viewportRefusal(_ args: ControlArgs) -> ControlError? {
        guard args.viewport != nil,
            args.dir != nil || args.drawer != nil || args.float == true || args.width != nil || args.height != nil
        else { return nil }
        return ControlError(
            .badRequest,
            "page.open takes viewport without dir, drawer, float, width or height: the page keeps its own size.")
    }

    // A page takes an idle shell's edge, and one running a program only with `force`.
    private func openDrawerPage(
        _ address: String, at edge: DrawerEdge, cwd: URL?, launch: (String) -> PageLaunch, for request: ControlRequest
    ) -> Result<(WindowController, TabID, Int), ControlError> {
        openOverTab(address, cwd: cwd, for: request) { place, controller, address, folder in
            let held = controller.drawerHandle(edge)
            if let held, let refusal = Self.replacementRefusal(of: held, at: edge, for: request) {
                return .failure(refusal)
            }
            let isCallersTab = (try? caller(request).get()).map { $0.window === place.window && $0.tab == place.id }
            if let held,
                let refusal = localPageScope(for: request)?.drawerRefusal(
                    at: edge, owner: PageCallerScope.ownership(of: held), inCallersTab: isCallersTab == true)
            {
                return .failure(refusal)
            }
            if request.args.force != true, let held, held.page == nil,
                let stakes = place.window.closeStakes(pane: held, in: place.id), stakes.needsForce
            {
                return .failure(stakes.refusal(closing: CloseWarning.drawerName(edge)))
            }
            return .success(controller.openDrawerPage(launch(address), at: edge, cwd: folder))
        }
    }

    // Closing the caller's own pane would close the page it opened, and a relayed caller reaches only pages it opened.
    static func replacementRefusal(
        of held: PaneHandle, at edge: DrawerEdge, for request: ControlRequest
    ) -> ControlError? {
        let caller = request.caller
        let name = CloseWarning.drawerName(edge)
        if caller?.pane == nil, request.args.pane == nil {
            return ControlError(
                .badRequest,
                "A page in \(name) would replace what it holds. Name a pane of the tab with --pane: outside a pane, "
                    + "zen has no tab of its own.")
        }
        if held.page == nil, held.token == caller?.pane {
            return ControlError(
                .refused, "This pane is \(name), so a page there would end it. Open the page in the other drawer.")
        }
        if caller?.terminal != nil, held.page == nil || held.record.parent != caller?.pane {
            return ControlError(
                .refused,
                "From another machine, a page replaces only a page its pane opened, and \(name) holds another pane.")
        }
        return nil
    }

    // A float or drawer page opens in its caller's tab, or the tab `pane` names.
    private func openOverTab(
        _ address: String, cwd: URL?, for request: ControlRequest,
        open: (TabPlace, TabController, String, URL?) -> Result<Int, ControlError>
    ) -> Result<(WindowController, TabID, Int), ControlError> {
        let place: Result<(window: WindowController, tab: TabID?), ControlError> =
            request.args.pane == nil
            ? caller(request).map { ($0.window, $0.tab) } : splitAnchor(request).map { ($0.window, $0.tab) }
        return place.flatMap { place in
            guard let tab = place.tab, let controller = place.window.controller(tab) else {
                return .failure(ControlError(.refused, "No tab is open here."))
            }
            let local = controller.machine().name == nil
            let folder = local ? cwd ?? controller.sessionCWD : controller.sessionCWD
            return Self.pageAddress(address, in: folder, local: local).flatMap { address in
                open(TabPlace(window: place.window, id: tab), controller, address, folder)
                    .map { (place.window, tab, $0) }
            }
        }
    }

    // A page splits beside a terminal or another page alike, and `heldIn` names a drawer or float it can't split.
    private func splitAnchor(
        _ request: ControlRequest
    ) -> Result<(window: WindowController, tab: TabID, token: Int, cwd: URL?, heldIn: String?), ControlError> {
        if let place = pages.page(request.args.pane, for: request) {
            return .success((place.window, place.tab, place.pane.token, nil, Self.heldIn(place.pane)))
        }
        return pane(request.args.pane, for: request).map { place in
            (place.window, place.tab, place.pane.token, place.pane.cwd, Self.heldIn(place.pane))
        }
    }

    private static func heldIn(_ pane: PaneHandle) -> String? {
        switch pane.location {
        case .tree: nil
        case .drawer: "a drawer"
        case .float: "a float"
        case .scratch: "Scratch"
        }
    }

    private func tabAnchor(_ request: ControlRequest) -> Result<
        (window: WindowController, workspace: WorkspaceID), ControlError
    > {
        guard request.args.pane != nil else { return caller(request).map { ($0.window, $0.workspace) } }
        return splitAnchor(request).flatMap { anchor in
            guard let workspace = anchor.window.workspaceID(of: anchor.tab) else {
                return .failure(ControlError(.notFound, "There is no pane \(anchor.token)."))
            }
            return .success((anchor.window, workspace))
        }
    }
}
