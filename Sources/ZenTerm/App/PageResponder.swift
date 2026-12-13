import ControlProtocol
import Foundation
import PageKit
import TabKit

struct PagePlace {
    let window: WindowController
    let tab: TabID
    let page: PageHandle
}

// Answers the `page.*` commands, and `pane.focus` and `pane.close` when they address a web pane.
@MainActor
struct PageResponder {
    let windows: () -> [WindowController]
    let raise: (WindowController) -> Void
    private let settleSeconds = 15.0
    private let readSeconds = 10.0

    func locate(page token: Int) -> PagePlace? {
        for window in windows() {
            if let (tab, page) = window.pages().first(where: { $0.page.token == token }) {
                return PagePlace(window: window, tab: tab, page: page)
            }
        }
        return nil
    }

    // A name reaches the caller's own web pane first, and another web pane only when no terminal answers to it, so a
    // web pane never takes a name a terminal answered to before.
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
            if let caller = request.caller?.pane, let own = named.first(where: { $0.page.record.parent == caller }) {
                return own
            }
            return windows().allSatisfy { $0.panes(named: name).isEmpty } ? named.first : nil
        case nil:
            return request.caller?.pane.flatMap(locate(page:))
        }
    }

    func navigatePage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No web pane answers to that address.")))
        }
        let page = place.page.page
        switch (request.args.address, request.args.navigation) {
        case (let address?, nil):
            do {
                try page.load(address, folder: request.caller?.cwd.map { URL(fileURLWithPath: $0) })
            } catch {
                return reply(.failure(ControlError(.badRequest, error.message)))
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
        let (settleSeconds, readSeconds) = (settleSeconds, readSeconds)
        Task { @MainActor in
            let load = await page.settled(within: settleSeconds)
            do {
                let text = try await page.text(within: readSeconds)
                reply(
                    .success(PageResult(pane: token, url: load.url, title: load.title, error: load.error, text: text)))
            } catch PageReadError.timedOut(let seconds) {
                reply(.failure(ControlError(.refused, "The page did not answer within \(Int(seconds)) seconds.")))
            } catch PageReadError.replaced {
                reply(.failure(ControlError(.refused, "The page loaded another document before its text was read.")))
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
        if let stakes = place.window.closeStakes(closingTabOf: place.tab), stakes.needsForce, request.args.force != true
        {
            return .failure(stakes.refusal(closing: "pane \(place.page.token)"))
        }
        if request.args.dryRun != true { place.window.removePane(place.page.token, in: place.tab, by: .agent) }
        return .success(NoPayload())
    }

    func answerSettled(_ token: Int, reply: @escaping (ControlReply) -> Void) {
        guard let place = locate(page: token) else {
            return reply(.failure(ControlError(.notFound, "Web pane \(token) closed before its page loaded.")))
        }
        let page = place.page.page
        let settleSeconds = settleSeconds
        Task { @MainActor in
            let load = await page.settled(within: settleSeconds)
            reply(.success(PageResult(pane: token, url: load.url, title: load.title, error: load.error)))
        }
    }
}
