import AppKit
import ControlProtocol

extension ControlResponder {
    func snapshotPane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard request.args.pane != nil else {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs a pane.")))
        }
        if let path = request.args.path, !path.hasPrefix("/") {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs an absolute path, not \(path).")))
        }
        let target: (token: Int, content: NSView, window: WindowController)
        if let place = pages.page(request.args.pane, for: request) {
            target = (place.page.token, place.page.page.view, place.window)
        } else {
            guard request.caller?.terminal == nil else {
                return reply(.failure(ControlError(.notFound, "The web pane is closed.")))
            }
            switch pane(request.args.pane, for: request) {
            case .failure(let error): return reply(.failure(error))
            case .success(let place): target = (place.pane.token, place.pane.surface.view, place.window)
            }
        }
        Task { @MainActor in
            do {
                let relayed = request.caller?.terminal != nil
                let result = try await PaneSnapshot.take(
                    token: target.token, content: target.content, window: target.window.window,
                    path: relayed ? nil : request.args.path
                ) {
                    PaneSnapshot.isInShownTab(target.token, of: target.window.listing())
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
