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
                .failure(ControlError(.badRequest, "A web float waits for its URL with page.wait.")))
        }
        if args.float == true, args.dir != nil || args.newTab == true || args.width != nil || args.height != nil {
            return reply(
                .failure(
                    ControlError(
                        .badRequest,
                        "page.open takes float without dir, new_tab, width or height: a float covers its tab at "
                            + "the float's size.")))
        }
        let sizing: (axis: SplitAxis, size: PaneExtent)?
        switch Self.pageSize(request.args) {
        case .failure(let error): return reply(.failure(error))
        case .success(let size): sizing = size
        }
        let record = PaneRecord(name: request.args.name, parent: request.caller?.pane)
        let opened: Result<(WindowController, TabID, Int), ControlError>
        if request.args.float == true {
            opened = openFloatPage(address, cwd: folder, record: record, for: request)
        } else if request.args.newTab == true || request.args.dir == nil {
            opened = tabAnchor(request).flatMap { context in
                let workspace = context.window.runningWorkspaces().first { $0.id == context.workspace }
                let local = workspace?.machine == nil
                let cwd = local ? folder ?? workspace?.folder : workspace?.folder
                return Self.pageAddress(address, in: cwd, local: local).flatMap { address in
                    guard
                        let (tab, token) = context.window.openPageTab(
                            in: context.workspace, address: address, cwd: cwd, record: record)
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
                            address, beside: anchor.token, in: anchor.tab,
                            toward: request.args.dir == .down ? .down : .right, cwd: cwd, record: record)
                    else { return .failure(ControlError(.refused, "Pane \(anchor.token) has no room to split.")) }
                    return .success((anchor.window, anchor.tab, token))
                }
            }
        }
        switch opened {
        case .failure(let error): reply(.failure(error))
        case .success(let (window, tab, token)):
            if request.args.float == true || request.args.focus == true {
                window.focusPage(token, in: tab)
                raise(window)
            }
            let sized = sizing.map { sizePane(token, in: tab, of: window, axis: $0.axis, to: $0.size) }
            pages.answerSettled(token, waitingFor: request.args.waitFor, sized: sized, reply: reply)
        }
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

    // A float opens over its caller's tab, or the tab `pane` names.
    private func openFloatPage(
        _ address: String, cwd: URL?, record: PaneRecord, for request: ControlRequest
    ) -> Result<(WindowController, TabID, Int), ControlError> {
        let place: Result<(window: WindowController, tab: TabID?), ControlError> =
            request.args.pane == nil
            ? caller(request).map { ($0.window, $0.tab) } : splitAnchor(request).map { ($0.window, $0.tab) }
        return place.flatMap { place in
            guard let tab = place.tab, let controller = place.window.controller(tab) else {
                return .failure(ControlError(.refused, "No tab could open a float here."))
            }
            let local = controller.machine().name == nil
            let folder = local ? cwd ?? controller.sessionCWD : controller.sessionCWD
            return Self.pageAddress(address, in: folder, local: local).map { address in
                (place.window, tab, controller.openFloatPage(address, cwd: folder, record: record))
            }
        }
    }

    // A page splits beside a terminal pane or a web pane alike, and `heldIn` names a drawer or float it can't split.
    private func splitAnchor(
        _ request: ControlRequest
    ) -> Result<(window: WindowController, tab: TabID, token: Int, cwd: URL?, heldIn: String?), ControlError> {
        if let place = pages.page(request.args.pane, for: request) {
            return .success((place.window, place.tab, place.pane.token, nil, nil))
        }
        return pane(request.args.pane, for: request).map { place in
            let heldIn = place.pane.location == .tree ? nil : place.pane.drawer != nil ? "a drawer" : "a float"
            return (place.window, place.tab, place.pane.token, place.pane.cwd, heldIn)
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
