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
        let folder = request.caller?.cwd.map { URL(fileURLWithPath: $0) }
        do {
            _ = try PageAddress.url(from: address, folder: folder)
        } catch {
            return reply(.failure(ControlError(.badRequest, error.message)))
        }
        let record = PaneRecord(name: request.args.name, parent: request.caller?.pane)
        let opened: Result<(WindowController, TabID, Int), ControlError>
        if request.args.newTab == true || request.args.dir == nil {
            opened = tabAnchor(request).flatMap { context in
                guard
                    let (tab, token) = context.window.openPageTab(
                        in: context.workspace, address: address, cwd: folder, record: record)
                else { return .failure(ControlError(.refused, "No tab could open here.")) }
                return .success((context.window, tab, token))
            }
        } else {
            opened = splitAnchor(request).flatMap { anchor in
                if let held = anchor.heldIn {
                    return .failure(
                        ControlError(
                            .refused, "Pane \(anchor.token) is \(held), which a page can't split. Open it with --tab."))
                }
                guard
                    let token = anchor.window.openPage(
                        address, beside: anchor.token, in: anchor.tab,
                        toward: request.args.dir == .down ? .down : .right,
                        cwd: folder ?? anchor.cwd,
                        record: record)
                else { return .failure(ControlError(.refused, "Pane \(anchor.token) has no room to split.")) }
                return .success((anchor.window, anchor.tab, token))
            }
        }
        switch opened {
        case .failure(let error): reply(.failure(error))
        case .success(let (window, tab, token)):
            if request.args.focus == true {
                window.focusPage(token, in: tab)
                raise(window)
            }
            pages.answerSettled(token, reply: reply)
        }
    }

    // A page splits beside a terminal pane or a web pane alike, and `heldIn` names a drawer or float it can't split.
    private func splitAnchor(
        _ request: ControlRequest
    ) -> Result<(window: WindowController, tab: TabID, token: Int, cwd: URL?, heldIn: String?), ControlError> {
        if let place = pages.page(request.args.pane, for: request) {
            return .success((place.window, place.tab, place.page.token, nil, nil))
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
