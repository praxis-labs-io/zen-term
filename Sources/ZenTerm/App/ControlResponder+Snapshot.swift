import AppKit
import ControlProtocol
import TabKit

extension ControlResponder {
    func snapshotPane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard request.args.pane != nil else {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs a pane.")))
        }
        if let path = request.args.path, !path.hasPrefix("/") {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs an absolute path, not \(path).")))
        }
        let address: String?
        let target: (token: Int, content: NSView, window: WindowController, tab: TabID)
        if let place = pages.page(request.args.pane, for: request) {
            if let refusal = PageResponder.floatRefusal(place) { return reply(.failure(refusal)) }
            address = nil
            target = (place.pane.token, place.page.view, place.window, place.tab)
        } else {
            guard request.caller?.terminal == nil else {
                return reply(.failure(ControlError(.notFound, "The web pane is closed.")))
            }
            switch pane(request.args.pane, for: request) {
            case .failure(let error): return reply(.failure(error))
            case .success(let place):
                let view =
                    switch place.pane.content {
                    case .terminal(let surface): surface.view
                    case .page(let page): page.view
                    }
                address = place.pane.surface.flatMap(terminalAddress)
                target = (place.pane.token, view, place.window, place.tab)
            }
        }
        guard let floatRevision = PageFloats.snapshotRevision(in: target.window.window),
            !target.window.pages().contains(where: { $0.tab == target.tab && $0.page.location == .float })
        else {
            return reply(
                .failure(
                    ControlError(
                        .refused,
                        "Pane \(target.token) is under a web float a person acts on, so zen does not capture it "
                            + "while the float is open.")))
        }
        Task { @MainActor in
            do {
                let relayed = request.caller?.terminal != nil
                let result = try await PaneSnapshot.take(
                    token: target.token, address: address, content: target.content, window: target.window.window,
                    path: relayed ? nil : request.args.path
                ) {
                    PaneSnapshot.isInShownTab(target.token, of: target.window.listing())
                        && PageFloats.snapshotRevision(in: target.window.window) == floatRevision
                }
                reply(.success(relayed ? try await PaneSnapshot.carryingBytes(result) : result))
            } catch let error as ControlError {
                reply(.failure(error))
            } catch {
                reply(
                    .failure(ControlError(.failed, "The window could not be captured: \(error.localizedDescription)")))
            }
        }
    }
}
