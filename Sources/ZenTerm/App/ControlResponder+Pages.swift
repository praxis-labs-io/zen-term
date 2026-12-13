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
            opened = caller(request).flatMap { context in
                guard
                    let (tab, token) = context.window.openPageTab(
                        in: context.workspace, address: address, cwd: folder, record: record)
                else { return .failure(ControlError(.refused, "No tab could open here.")) }
                return .success((context.window, tab, token))
            }
        } else {
            opened = splitAnchor(request).flatMap { anchor in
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

    // A page splits beside a terminal pane or a web pane alike.
    private func splitAnchor(
        _ request: ControlRequest
    ) -> Result<(window: WindowController, tab: TabID, token: Int, cwd: URL?), ControlError> {
        switch pane(request.args.pane, for: request) {
        case .success(let place):
            return .success((place.window, place.tab, place.pane.token, place.pane.cwd))
        case .failure(let error):
            guard let place = pages.page(request.args.pane, for: request) else { return .failure(error) }
            return .success((place.window, place.tab, place.page.token, nil))
        }
    }
}
