import AppKit
import ControlProtocol
import PageKit
import TabKit

extension ControlResponder {
    func snapshotPane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard request.args.pane != nil else {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs a pane.")))
        }
        if let path = request.args.path, !path.hasPrefix("/") {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs an absolute path, not \(path).")))
        }
        let selector = request.args.selector
        if selector?.isEmpty == true {
            return reply(.failure(ControlError(.badRequest, "pane.snapshot needs a selector that is not empty.")))
        }
        let address: String?
        let target: (token: Int, content: NSView, page: PageSurface?, window: WindowController, tab: TabID)
        if let place = pages.page(request.args.pane, for: request) {
            if let refusal = PageResponder.floatRefusal(place) { return reply(.failure(refusal)) }
            address = nil
            target = (place.pane.token, place.page.view, place.page, place.window, place.tab)
        } else {
            guard request.caller?.terminal == nil else {
                return reply(.failure(ControlError(.notFound, "The page is closed.")))
            }
            switch pane(request.args.pane, for: request) {
            case .failure(let error): return reply(.failure(error))
            case .success(let place):
                let content: (view: NSView, page: PageSurface?) =
                    switch place.pane.content {
                    case .terminal(let surface): (surface.view, nil)
                    case .page(let page): (page.view, page)
                    }
                address = place.pane.surface.flatMap(terminalAddress)
                target = (place.pane.token, content.view, content.page, place.window, place.tab)
            }
        }
        let isUnderFloat = {
            target.window.pages().contains(where: { $0.tab == target.tab && $0.page.location == .float })
        }
        let capture = PaneSnapshot.capture(
            of: target.token, isPage: target.page != nil, isElement: selector != nil,
            drawsPage: target.content.window == nil || target.page?.viewport != nil,
            in: target.window.listing())
        if case .failure(let error) = capture { return reply(.failure(error)) }
        if case .success(.page) = capture, let page = target.page {
            guard !isUnderFloat() else { return reply(.failure(Self.underFloat(target.token))) }
            Task { @MainActor in
                do {
                    let relayed = request.caller?.terminal != nil
                    let result = try await PaneSnapshot.takePage(
                        token: target.token, page: page, selector: selector, settle: pages.waits.settle,
                        path: relayed ? nil : request.args.path
                    ) { isUnderFloat() ? Self.underFloat(target.token) : nil }
                    reply(.success(relayed ? try await PaneSnapshot.carryingBytes(result) : result))
                } catch let error as ControlError {
                    reply(.failure(error))
                } catch {
                    reply(
                        .failure(
                            ControlError(.failed, "The page could not be captured: \(error.localizedDescription)")))
                }
            }
            return
        }
        guard let floatRevision = PageFloats.snapshotRevision(in: target.window.window), !isUnderFloat() else {
            return reply(.failure(Self.underFloat(target.token)))
        }
        Task { @MainActor in
            do {
                let relayed = request.caller?.terminal != nil
                let path = relayed ? nil : request.args.path
                let result: SnapshotResult
                do {
                    result = try await PaneSnapshot.take(
                        token: target.token, address: address, content: target.content, window: target.window.window,
                        path: path
                    ) {
                        PaneSnapshot.isInShownTab(target.token, of: target.window.listing())
                            && PageFloats.snapshotRevision(in: target.window.window) == floatRevision
                            && !isUnderFloat()
                    }
                } catch is PaneSnapshot.ScreenLocked {
                    guard let page = target.page else { throw PaneSnapshot.screenLocked(target.token) }
                    result = try await PaneSnapshot.takePage(
                        token: target.token, page: page, selector: nil, settle: pages.waits.settle, path: path
                    ) { isUnderFloat() ? Self.underFloat(target.token) : nil }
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

    private static func underFloat(_ token: Int) -> ControlError {
        ControlError(
            .refused,
            "Pane \(token) is under a page float a person acts on, so zen does not capture it while the float is open.")
    }
}
