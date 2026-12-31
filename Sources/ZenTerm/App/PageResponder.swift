import ControlProtocol
import Foundation
import PageKit
import TabKit

struct PagePlace {
    let window: WindowController
    let tab: TabID
    let pane: PaneHandle
    let page: PageSurface

    init?(window: WindowController, tab: TabID, pane: PaneHandle) {
        guard let page = pane.page else { return nil }
        self.window = window
        self.tab = tab
        self.pane = pane
        self.page = page
    }
}

// Answers the `page.*` commands, and `pane.focus` and `pane.close` when they address a page.
@MainActor
struct PageResponder {
    struct Waits {
        var settle = 15.0
        var text = 15.0
        var script = 10.0
        var layout = 2.0
    }

    let windows: () -> [WindowController]
    let raise: (WindowController) -> Void
    let localScope: (ControlRequest) -> PageCallerScope?
    var waits = Waits()

    func locate(page token: Int) -> PagePlace? {
        for window in windows() {
            if let (tab, pane) = window.page(token: token) { return PagePlace(window: window, tab: tab, pane: pane) }
        }
        return nil
    }

    func locatePane(_ token: Int) -> (window: WindowController, tab: TabID, pane: PaneHandle)? {
        for window in windows() {
            if let found = window.pane(token: token) { return (window, found.tab, found.pane) }
        }
        return nil
    }

    // A name reaches the caller's own page first, and another page only when no terminal answers to it, so a
    // page never takes a name a terminal answered to before.
    func page(_ address: ControlAddress.Pane?, for request: ControlRequest) -> PagePlace? {
        switch address {
        case .token(let token)?:
            return locate(page: token)
        case .name(let name)?:
            if let token = Int(name) { return locate(page: token) }
            let named = windows().flatMap { window in
                window.pages().filter { $0.page.record.name == name }.compactMap {
                    PagePlace(window: window, tab: $0.tab, pane: $0.page)
                }
            }
            let eligible: [PagePlace]
            if RelayedCallerScope.pageCommands.contains(request.cmd), let scope = localScope(request) {
                eligible = named.filter { scope.refusal(of: request.cmd, targeting: $0.pane) == nil }
            } else {
                eligible = named
            }
            if let caller = request.caller?.pane, let own = eligible.first(where: { $0.pane.record.parent == caller }) {
                return own
            }
            return windows().allSatisfy { $0.panes(named: name).isEmpty } ? eligible.first ?? named.first : nil
        case nil:
            return request.caller?.pane.flatMap(locate(page:))
        }
    }

    func navigatePage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No page answers to that address.")))
        }
        if request.args.waitFor != nil, let refusal = Self.floatRefusal(place) { return reply(.failure(refusal)) }
        let page = place.page
        switch (request.args.address, request.args.navigation) {
        case (let address?, nil):
            do {
                let local = page.tunnel == nil
                let targetFolder = place.window.controller(place.tab)?.sessionCWD
                let callerFolder = request.caller?.cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
                let folder = local ? callerFolder ?? targetFolder : targetFolder
                let url = try TypedAddress.url(from: address, folder: folder, local: local, requiringFile: true)
                page.load(PageAgentNavigation(url: url))
            } catch {
                return reply(.failure(ControlError(.badRequest, error.message())))
            }
        case (nil, .back?), (nil, .forward?):
            let back = request.args.navigation == .back
            Task {
                await page.waitForCover()
                guard back ? page.goBackForAgent() : page.goForwardForAgent() else {
                    let direction = back ? "back" : "forward"
                    return reply(
                        .failure(
                            ControlError(
                                .refused, "Page \(place.pane.token) has nothing to go \(direction) to.")))
                }
                answerSettled(place.pane.token, waitingFor: request.args.waitFor, reply: reply)
            }
            return
        case (nil, .reload?):
            page.reload()
        default:
            return reply(.failure(ControlError(.badRequest, "page.navigate takes an address or one navigation.")))
        }
        answerSettled(place.pane.token, waitingFor: request.args.waitFor, reply: reply)
    }

    // A script in a page a person is signing in to could read what they type.
    static func floatRefusal(_ place: PagePlace) -> ControlError? {
        guard place.pane.location == .float else { return nil }
        return ControlError(
            .refused,
            "Page \(place.pane.token) is a float a person acts on, so zen does not read it, run script in it or "
                + "capture it while it is open. A script could read what they type.")
    }

    func readPage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No page answers to that address.")))
        }
        if let refusal = Self.floatRefusal(place) { return reply(.failure(refusal)) }
        let token = place.pane.token
        let page = place.page
        let waits = waits
        let wantsLinks = request.args.links == true
        Task { @MainActor in
            let load = await page.settled(within: waits.settle)
            if let covered = Self.failedRead(of: page, token: token) { return reply(.success(covered)) }
            do {
                async let text = page.text(within: waits.script)
                async let links = wantsLinks ? page.links(within: waits.script) : nil
                async let overflow = page.sidewaysOverflow(within: waits.script)
                let (shown, found, widths) = try await (text, links, overflow)
                if let covered = Self.failedRead(of: page, token: token) { return reply(.success(covered)) }
                reply(
                    .success(
                        PageResult(
                            pane: token, url: load.url, title: load.title, status: load.status, error: load.error,
                            text: shown, links: found?.map { PageResult.Link(text: $0.text, url: $0.url) },
                            downloads: Self.downloads(page.downloads),
                            overflow: widths.map {
                                PageResult.Overflow(document: $0.documentWidth, viewport: $0.viewportWidth)
                            })))
            } catch {
                if let covered = Self.failedRead(of: page, token: token) { return reply(.success(covered)) }
                reply(.failure(Self.unreadable(error)))
            }
        }
    }

    private static func unreadable(_ error: Error) -> ControlError {
        switch error {
        case PageScriptError.timedOut(let seconds):
            ControlError(.refused, "The page did not answer within \(Int(seconds)) seconds.")
        case PageScriptError.replaced:
            ControlError(.refused, "The page loaded another document before its text was read.")
        default:
            ControlError(.refused, "The page's text could not be read: \(error.localizedDescription)")
        }
    }

    func resizePage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let viewport = request.args.viewport else {
            return reply(.failure(ControlError(.badRequest, "page.resize needs a viewport.")))
        }
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No page answers to that address.")))
        }
        let token = place.pane.token
        guard place.pane.location != .float else {
            return reply(.failure(ControlError(.refused, "Page \(token) is a float, which keeps the float's size.")))
        }
        let page = place.page
        let seconds = waits.layout
        place.window.controller(place.tab).map(place.window.layOutUnmounted)
        page.viewport = viewport.fixedSize
        Task { @MainActor in
            guard await page.laidOutAtViewport(within: seconds) else {
                let size = viewport.fixedSize == nil ? "its pane's size" : viewport.text
                return reply(
                    .failure(
                        ControlError(
                            .failed,
                            "The page did not lay out at \(size) within \(Int(seconds)) seconds. It keeps that size.")))
            }
            reply(.success(PageResizeResult(pane: token, viewport: page.viewport.map(ListResult.Size.init))))
        }
    }

    // A failure covering the page answers its address and error, never the text of the page beneath it.
    private static func failedRead(of page: PageSurface, token: Int) -> PageResult? {
        guard let failure = page.failure else { return nil }
        return PageResult(
            pane: token, url: page.url?.absoluteString, title: page.title, status: page.status, error: failure.message,
            downloads: downloads(page.downloads))
    }

    func evalPage(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard let script = request.args.script else {
            return reply(.failure(ControlError(.badRequest, "page.eval needs a script.")))
        }
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No page answers to that address.")))
        }
        if let refusal = Self.floatRefusal(place) { return reply(.failure(refusal)) }
        let token = place.pane.token
        let page = place.page
        let waits = waits
        let window = request.args.animate == true ? place.window.window : nil
        Task { @MainActor in
            let load = await page.settled(within: waits.settle)
            if let error = load.error { return reply(.failure(ControlError(.refused, error))) }
            if let hidden = (page.window ?? window).flatMap(HiddenWindow.init), window != nil {
                return reply(.failure(Self.cannotAnimate(token, hidden)))
            }
            let watch = window.map { _ in PageAnimationWatch(page) }
            let outcome: Result<String, any Error>
            do {
                if let window {
                    outcome = .success(
                        try await page.animating(in: window) {
                            defer { watch?.look() }
                            return try await page.evaluate(script, within: waits.script)
                        })
                } else {
                    outcome = .success(try await page.evaluate(script, within: waits.script))
                }
            } catch {
                outcome = .failure(error)
            }
            let stopped = watch?.end().map(Self.stoppedAnimating)
            do {
                let value = try JSONDecoder().decode(JSONValue.self, from: Data(outcome.get().utf8))
                reply(
                    .success(
                        PageEvalResult(
                            pane: token, value: value, animated: watch.map { _ in stopped == nil }, error: stopped)))
            } catch let error as PageScriptError {
                let reasons = [Self.describe(error), stopped].compactMap { $0 }
                reply(.failure(ControlError(.refused, reasons.joined(separator: " "))))
            } catch PageAnimationError.noFrame(let seconds) {
                reply(
                    .failure(
                        ControlError(
                            .refused,
                            "The page got no animation frame within \(Int(seconds)) seconds. The script did not run.")))
            } catch {
                reply(
                    .failure(
                        ControlError(.refused, "The script's value could not be read: \(error.localizedDescription)")))
            }
        }
    }

    private static func cannotAnimate(_ token: Int, _ hidden: HiddenWindow) -> ControlError {
        ControlError(
            .refused,
            "Page \(token) cannot animate while \(hidden.reason). The script did not run.")
    }

    private static func stoppedAnimating(_ hidden: HiddenWindow) -> String {
        "The page stopped animating during the call, since \(hidden.reason)."
    }

    // A URL wait can match an earlier visit. A message wait needs a live parent and a fresh window.zen.send(value).
    func waitPage(_ request: ControlRequest, hangup: ControlHangup, reply: @escaping (ControlReply) -> Void) {
        if let text = request.args.url, text.isEmpty {
            return reply(.failure(ControlError(.badRequest, "page.wait needs a non-empty url to wait for.")))
        }
        guard let place = page(request.args.pane, for: request) else {
            return reply(.failure(ControlError(.notFound, "No page answers to that address.")))
        }
        let seconds = min(max(request.args.timeout ?? ControlWire.defaultPaneWait, 1), ControlWire.longestPaneWait)
        let token = place.pane.token
        let opened = place.window.listing(of: place.pane, in: place.tab)
        let wait: Task<Void, Never>
        if let text = request.args.url {
            wait = holdWait(token: token, opened: opened, reply: reply) {
                let reached = await place.page.visits.wait(
                    containing: text, exactPath: request.args.exactPath == true, within: Double(seconds))
                return switch reached {
                case .reached(let url): { WaitResult(reason: .url, url: url.absoluteString, pane: $0) }
                case .ended: { WaitResult(reason: .closed, pane: $0) }
                case .timedOut: { WaitResult(reason: .timeout, pane: $0) }
                case .cancelled: nil
                }
            }
        } else {
            let parent = place.pane.record.parent
            if let refusal = Self.messageWaitRefusal(
                for: token, parent: parent, caller: request.caller?.pane,
                parentExists: parent.map { locatePane($0) != nil } ?? false)
            {
                return reply(.failure(refusal))
            }
            wait = holdWait(token: token, opened: opened, reply: reply) {
                let outcome = await place.page.messages.wait(within: Double(seconds))
                return { Self.messageWaitResult(outcome, pane: $0) }
            }
        }
        hangup.onHangup { wait.cancel() }
    }

    static func messageWaitRefusal(for token: Int, parent: Int?, caller: Int?, parentExists: Bool) -> ControlError? {
        guard let parent else {
            return ControlError(.refused, "Page \(token) has no parent pane.")
        }
        guard caller == parent, parentExists else {
            return ControlError(.refused, "Only page \(token)'s parent pane can wait for messages from it.")
        }
        return nil
    }

    static func messageWaitResult(_ outcome: PageMessages.Outcome, pane: ListResult.Pane) -> WaitResult? {
        switch outcome {
        case .message(let value): WaitResult(reason: .message, value: value, pane: pane)
        case .ended: WaitResult(reason: .closed, pane: pane)
        case .timedOut: WaitResult(reason: .timeout, pane: pane)
        case .cancelled: nil
        }
    }

    private func holdWait(
        token: Int, opened: ListResult.Pane, reply: @escaping (ControlReply) -> Void,
        awaitOutcome: @escaping @MainActor () async -> ((ListResult.Pane) -> WaitResult?)?
    ) -> Task<Void, Never> {
        Task { @MainActor in
            guard let build = await awaitOutcome() else { return }
            let pane = locate(page: token).map { $0.window.listing(of: $0.pane, in: $0.tab) } ?? opened
            if let result = build(pane) { reply(.success(result)) }
        }
    }

    // Answers at once without waiting for a load: the console is what the page has logged so far.
    func consolePage(_ request: ControlRequest) -> ControlReply {
        guard let place = page(request.args.pane, for: request) else {
            return .failure(ControlError(.notFound, "No page answers to that address."))
        }
        let entries = place.page.console.entries(after: request.args.after ?? 0).map { entry in
            PageConsoleResult.Entry(
                seq: entry.seq, kind: PageConsoleResult.Entry.Kind(entry.kind), text: entry.text, source: entry.source)
        }
        return .success(PageConsoleResult(pane: place.pane.token, entries: entries))
    }

    // None is left out, so a page that downloaded nothing answers as it did before downloads.
    private static func downloads(_ downloads: PageDownloads) -> [PageResult.Download]? {
        guard !downloads.items.isEmpty else { return nil }
        return downloads.items.map { item in
            switch item.state {
            case .inProgress: PageResult.Download(path: item.file.path, state: .inProgress)
            case .done: PageResult.Download(path: item.file.path, state: .done)
            case .failed(let reason): PageResult.Download(path: item.file.path, state: .failed, error: reason)
            }
        }
    }

    private static func describe(_ error: PageScriptError) -> String {
        switch error {
        case .threw(let message): "The script threw: \(message)"
        case .unencodable(let reason): "The script's value cannot be returned as JSON: \(reason)"
        case .timedOut(let seconds): "The script did not finish within \(Int(seconds)) seconds."
        case .replaced: "The page loaded another document before the script finished."
        }
    }

    func focusPageIfAddressed(_ request: ControlRequest) -> ControlReply? {
        guard let place = page(request.args.pane, for: request), request.args.pane != nil else { return nil }
        place.window.focusPage(place.pane.token, in: place.tab)
        raise(place.window)
        return .success(NoPayload())
    }

    func closePageIfAddressed(_ request: ControlRequest) -> ControlReply? {
        guard let place = page(request.args.pane, for: request), request.args.pane != nil else { return nil }
        if place.pane.location == .tree, let stakes = place.window.closeStakes(closingTabOf: place.tab),
            stakes.needsForce,
            request.args.force != true
        {
            return .failure(stakes.refusal(closing: "pane \(place.pane.token)"))
        }
        if request.args.dryRun != true { place.window.removePane(place.pane.token, in: place.tab, by: .agent) }
        return .success(NoPayload())
    }

    func answerSettled(
        _ token: Int, waitingFor text: String?, sized: Result<PaneBoundsResult, ControlError>? = nil,
        reply: @escaping (ControlReply) -> Void
    ) {
        guard let place = locate(page: token) else {
            return reply(.failure(ControlError(.notFound, "Page \(token) closed before it loaded.")))
        }
        let page = place.page
        let waits = waits
        Task { @MainActor in
            let bounds = try? sized?.get().bounds
            let sizeError: String? =
                if case .failure(let error)? = sized { error.message } else { nil }
            let load = await page.settled(within: waits.settle)
            guard let text, load.error == nil else {
                return reply(
                    .success(
                        PageResult(
                            pane: token, url: load.url, title: load.title, status: load.status,
                            error: load.error ?? sizeError, bounds: bounds,
                            viewport: page.viewport.map(ListResult.Size.init))))
            }
            let shown = await page.waitForText(text, within: waits.text)
            let error =
                page.failure?.message
                ?? (shown ? nil : "The page did not show \"\(text)\" within \(Int(waits.text)) seconds.")
            reply(
                .success(
                    PageResult(
                        pane: token, url: page.url?.absoluteString, title: page.title, status: page.status,
                        error: error ?? sizeError, bounds: bounds, viewport: page.viewport.map(ListResult.Size.init))))
        }
    }
}

extension PageViewport {
    var fixedSize: CGSize? {
        switch self {
        case .size(let width, let height): CGSize(width: width, height: height)
        case .fill: nil
        }
    }
}

extension ListResult.Size {
    init(_ size: CGSize) { self.init(width: size.width, height: size.height) }
}

extension PageConsoleResult.Entry.Kind {
    init(_ kind: PageConsole.Kind) {
        switch kind {
        case .warning: self = .warning
        case .error: self = .error
        case .exception: self = .exception
        case .load: self = .load
        }
    }
}
