import ControlProtocol
import Foundation
import PageKit
import PaneKit
import TabKit

struct PagePlace {
    let window: WindowController
    let tab: TabID
    let page: PageHandle
}

extension ControlResponder {
    private static let settleSeconds = 15.0

    func locate(page token: Int) -> PagePlace? {
        for window in windows() {
            if let (tab, page) = window.page(token: token) { return PagePlace(window: window, tab: tab, page: page) }
        }
        return nil
    }

    // A name reaches the caller's own web pane first, then any web pane of that name.
    func page(_ address: ControlAddress.Pane?, for request: ControlRequest) -> PagePlace? {
        switch address {
        case .token(let token)?:
            return locate(page: token)
        case .name(let name)?:
            if let token = Int(name) { return locate(page: token) }
            let named = windows().flatMap { window in
                window.pages().filter { $0.page.record.name == name }.map {
                    PagePlace(window: window, tab: $0.tab, page: $0.page)
                }
            }
            return named.first { $0.page.record.parent == request.caller?.pane } ?? named.first
        case nil:
            return request.caller?.pane.flatMap(locate(page:))
        }
    }

    func openPage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let address = request.args.address, !address.trimmingCharacters(in: .whitespaces).isEmpty else {
            return reply(.failure(ControlError(.badRequest, "page.open needs an address.")))
        }
        let folder = request.caller?.cwd.map { URL(fileURLWithPath: $0) }
        guard PageAddress.url(from: address, folder: folder) != nil else {
            return reply(.failure(ControlError(.badRequest, "\(address) names no page to load.")))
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
                let axis: SplitAxis = request.args.dir == .down ? .horizontal : .vertical
                guard
                    let token = anchor.window.openPage(
                        address, beside: anchor.token, in: anchor.tab, axis: axis, cwd: folder ?? anchor.cwd,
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
            answerSettled(token, reply: reply)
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
            guard let place = page(request.args.pane, for: request) else { return .failure(error) }
            return .success((place.window, place.tab, place.page.token, nil))
        }
    }

    func navigatePage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No web pane answers to that address.")))
        }
        let page = place.page.page
        switch (request.args.address, request.args.navigation) {
        case (let address?, nil):
            guard page.load(address, folder: request.caller?.cwd.map { URL(fileURLWithPath: $0) }) else {
                return reply(.failure(ControlError(.badRequest, "\(address) names no page to load.")))
            }
        case (nil, .back?):
            guard page.canGoBack else {
                return reply(
                    .failure(ControlError(.refused, "Web pane \(place.page.token) has no page to go back to.")))
            }
            page.goBack()
        case (nil, .forward?):
            guard page.canGoForward else {
                return reply(
                    .failure(ControlError(.refused, "Web pane \(place.page.token) has no page to go forward to.")))
            }
            page.goForward()
        case (nil, .reload?):
            page.reload()
        default:
            return reply(.failure(ControlError(.badRequest, "page.navigate takes an address or one navigation.")))
        }
        answerSettled(place.page.token, reply: reply)
    }

    func readPage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No web pane answers to that address.")))
        }
        let token = place.page.token
        let page = place.page.page
        Task { @MainActor in
            let load = await page.settled(within: Self.settleSeconds)
            do {
                let text = try await page.text()
                reply(
                    .success(PageResult(pane: token, url: load.url, title: load.title, error: load.error, text: text)))
            } catch {
                reply(
                    .failure(ControlError(.refused, "The page's text could not be read: \(error.localizedDescription)"))
                )
            }
        }
    }

    func focusPageIfAddressed(_ request: ControlRequest) -> ControlReply? {
        guard let place = page(request.args.pane, for: request), request.args.pane != nil else { return nil }
        place.window.focusPage(place.page.token, in: place.tab)
        raise(place.window)
        return .success(NoPayload())
    }

    func closePageIfAddressed(_ request: ControlRequest) -> ControlReply? {
        guard let place = page(request.args.pane, for: request), request.args.pane != nil else { return nil }
        if request.args.dryRun != true { place.window.removePane(place.page.token, in: place.tab) }
        return .success(NoPayload())
    }

    private func answerSettled(_ token: Int, reply: @escaping (ControlReply) -> Void) {
        guard let place = locate(page: token) else {
            return reply(.failure(ControlError(.notFound, "Web pane \(token) closed before its page loaded.")))
        }
        let page = place.page.page
        Task { @MainActor in
            let load = await page.settled(within: Self.settleSeconds)
            reply(.success(PageResult(pane: token, url: load.url, title: load.title, error: load.error)))
        }
    }
}
