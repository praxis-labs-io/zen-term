import AppKit
import WebKit

/// What a web pane's page reports to its host.
@MainActor
public protocol PageSurfaceDelegate: AnyObject {
    /// The URL, title, loading state or history changed.
    func pageDidChange(_ page: PageSurface)
    /// The person clicked into the page, so its pane takes focus.
    func pageWantsFocus(_ page: PageSurface)
}

/// How a load ended.
public struct PageLoad: Sendable, Equatable {
    public let url: String?
    public let title: String
    /// The HTTP status of the main document shown, nil for one not loaded over http.
    public let status: Int?
    /// Nil when the page loaded, else why it failed or that it was still loading at the deadline.
    public let error: String?
}

/// A web pane's page: a WKWebView, its history and the reads an agent makes of it.
@MainActor
public final class PageSurface: NSObject {
    public weak var delegate: PageSurfaceDelegate?
    public var view: NSView { webView }
    public var url: URL? { webView.url ?? pendingURL }
    public var title: String {
        webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url?.host() ?? url?.lastPathComponent ?? ""
    }
    public var isLoading: Bool { webView.isLoading }
    public var canGoBack: Bool { webView.canGoBack }
    public var canGoForward: Bool { webView.canGoForward }
    public private(set) var failure: String?
    /// The HTTP status of the main document shown, nil for one not loaded over http.
    public private(set) var status: Int?

    /// What the page has logged, kept across its loads.
    public internal(set) var console = PageConsole()

    // A page a script holds in a loop never answers, so its title falls back to the one WebKit last reported.
    private static let titleWait = Duration.seconds(2)
    var pauseBetweenTextProbes: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    private let webView: PageWebView
    private var pendingURL: URL?
    // Set from the call that starts a load, since WebKit reports `isLoading` only once the load begins.
    private var isNavigating = false
    // The navigation a load, reload or history move started, so its cancel is told from one a later load replaced.
    private var awaited: WKNavigation?
    // A page restored from the back-forward cache commits with no response, so each history entry keeps its status.
    private var response: (url: URL?, status: Int?)?
    private let statuses = NSMapTable<WKBackForwardListItem, NSNumber>.weakToStrongObjects()
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observations: [NSKeyValueObservation] = []
    // WebKit never answers a script whose document a load replaced, so a commit ends each race in flight.
    private var raceEnds: [UUID: () -> Void] = [:]

    // A pane scrolls like a terminal, with no scroller; the page still scrolls by trackpad, wheel and keys.
    private static let hidesScrollbars = WKUserScript(
        source: """
            const style = document.createElement('style');
            style.textContent = '* { scrollbar-width: none !important; }'
                + '::-webkit-scrollbar { display: none !important; }';
            document.documentElement.appendChild(style);
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    // Runs in the client world, so a page that patches the DOM's prototypes cannot change the list.
    private static let collectsLinks = """
        const loads = ['http:', 'https:', 'file:'];
        const links = [];
        for (const link of document.links) {
            if (!link.checkVisibility({ visibilityProperty: true })) continue;
            let url;
            try { url = new URL(link.href); } catch { continue; }
            if (!loads.includes(url.protocol)) continue;
            const image = link.querySelector('img[alt]');
            const text = (link.innerText || '').trim()
                || link.getAttribute('aria-label') || link.title || (image ? image.alt : '') || '';
            links.push({ text: text.replace(/\\s+/g, ' ').trim(), url: url.href });
        }
        return links;
        """

    private static let showsText = """
        const body = document.body;
        if (!body || !document.documentElement.checkVisibility()) return false;
        if (!body.checkVisibility() && getComputedStyle(body).display !== 'contents') return false;
        return body.innerText.includes(target);
        """

    // Follows the script's function, so a value that JSON cannot encode throws rather than answering null.
    private static let returnsJSON = """
        if (value === undefined) return 'null';
        let json;
        try { json = JSON.stringify(value); } catch (error) { return { unencodable: String(error.message) }; }
        if (json === undefined) return { unencodable: `it is a ${typeof value}.` };
        return json;
        """

    public override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.applicationNameForUserAgent = PageUserAgent.current
        configuration.userContentController.addUserScript(Self.hidesScrollbars)
        configuration.userContentController.addUserScript(PageConsoleRelay.forwardsConsole)
        let relay = PageConsoleRelay()
        configuration.userContentController.add(relay, contentWorld: .page, name: PageConsoleRelay.name)
        webView = PageWebView(frame: .zero, configuration: configuration)
        super.init()
        relay.page = self
        #if DEBUG
            webView.isInspectable = true
        #endif
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.onFocus = { [weak self] in
            guard let self else { return }
            self.delegate?.pageWantsFocus(self)
        }
        let changed: @Sendable (Any, Any) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated { self.map { $0.delegate?.pageDidChange($0) } }
        }
        let moved: @Sendable (Any, Any) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.delegate?.pageDidChange(self)
                self.settleWithinDocumentSoon()
            }
        }
        observations = [
            webView.observe(\.url) { [weak self] view, change in
                MainActor.assumeIsolated {
                    if let self, !self.isNavigating, !self.webView.isLoading {
                        self.rememberStatus(of: self.webView)
                    }
                }
                moved(view, change)
            },
            webView.observe(\.title, changeHandler: changed),
            webView.observe(\.isLoading, changeHandler: moved),
            webView.observe(\.canGoBack, changeHandler: changed),
            webView.observe(\.canGoForward, changeHandler: changed),
        ]
    }

    /// Loads what was typed, as `PageAddress` reads it. Throws, loading nothing, when it names nothing to load.
    public func load(_ typed: String, folder: URL? = nil) throws(PageAddress.Refusal) {
        load(try PageAddress.url(from: typed, folder: folder))
    }

    public func load(_ url: URL) {
        failure = nil
        pendingURL = url
        isNavigating = true
        awaited = nil
        if url.isFileURL {
            awaited = webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            awaited = webView.load(URLRequest(url: url))
        }
    }

    public func goBack() {
        awaited = webView.goBack()
        isNavigating = awaited != nil
    }

    public func goForward() {
        awaited = webView.goForward()
        isNavigating = awaited != nil
    }

    public func reload() {
        if webView.url == nil, let pendingURL { return load(pendingURL) }
        failure = nil
        awaited = nil
        awaited = webView.reload()
        isNavigating = awaited != nil
    }

    public func focus() { webView.window?.makeFirstResponder(webView) }

    public func end() {
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.stopLoading()
        resumeWaiters()
        endRaces()
        observations.removeAll()
    }

    /// Waits for the page in flight to finish, at most `seconds`, then reads its title, at most 2 seconds more.
    public func settled(within seconds: Double) async -> PageLoad {
        if isNavigating || webView.isLoading {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let id = UUID()
                loadWaiters[id] = continuation
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.loadWaiters.removeValue(forKey: id)?.resume()
                }
            }
        }
        let error =
            failure
            ?? (isNavigating || webView.isLoading ? "The page was still loading after \(Int(seconds)) seconds." : nil)
        let shown: String? = try? await race(within: Self.titleWait) { complete in
            webView.evaluateJavaScript("document.title", in: nil, in: .page) {
                complete($0.map { $0 as? String ?? "" })
            }
        }
        let title = shown.flatMap { $0.isEmpty ? nil : $0 } ?? self.title
        return PageLoad(url: url?.absoluteString, title: title, status: status, error: error)
    }

    /// The page's visible text, as its body's `innerText` reads. Throws `PageScriptError.timedOut` when the page
    /// does not answer within `seconds`, as when a script holds it in a loop.
    public func text(within seconds: Double) async throws -> String {
        let value: String? = try await race(within: .seconds(seconds)) { complete in
            webView.evaluateJavaScript("document.body ? document.body.innerText : ''", in: nil, in: .page) {
                complete($0.map { $0 as? String ?? "" })
            }
        }
        guard let value else { throw PageScriptError.timedOut(seconds) }
        return value
    }

    /// Runs `script` as the body of an async function in the page's own world, and returns its value as JSON text,
    /// `null` for none. Throws `PageScriptError`: what the script threw, a value JSON cannot encode, a deadline
    /// passed, or a load that replaced the document.
    public func evaluate(_ script: String, within seconds: Double) async throws -> String {
        let body = "const value = await (async () => {\n\(script)\n})();\n" + Self.returnsJSON
        do {
            let answer: PageEvalAnswer? = try await race(within: .seconds(seconds)) { complete in
                webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) {
                    complete($0.map(PageEvalAnswer.init))
                }
            }
            switch answer {
            case nil: throw PageScriptError.timedOut(seconds)
            case .json(let json): return json
            case .unencodable(let reason): throw PageScriptError.unencodable(reason)
            }
        } catch let error as PageScriptError {
            throw error
        } catch {
            let error = error as NSError
            throw PageScriptError.threw(
                error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
        }
    }

    /// The page's rendered links in document order, each with an http, https or file URL, the ones that
    /// load in a web pane. Throws `PageScriptError.timedOut` past `seconds`.
    public func links(within seconds: Double) async throws -> [PageLink] {
        let found: [[String: String]]? = try await race(within: .seconds(seconds)) { complete in
            webView.callAsyncJavaScript(
                Self.collectsLinks, arguments: [:], in: nil, in: .defaultClient
            ) {
                complete($0.map { $0 as? [[String: String]] ?? [] })
            }
        }
        guard let found else { throw PageScriptError.timedOut(seconds) }
        return found.compactMap { link in
            guard let text = link["text"], let url = link["url"] else { return nil }
            return PageLink(text: text, url: url)
        }
    }

    /// Waits until the page's visible text contains `text`, at most `seconds`, across loads that replace the
    /// document. False at the deadline.
    public func waitForText(_ text: String, within seconds: Double) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if !isNavigating, !webView.isLoading {
                do {
                    let shown: Bool? = try await race(within: ContinuousClock.now.duration(to: deadline)) { complete in
                        webView.callAsyncJavaScript(
                            Self.showsText, arguments: ["target": text], in: nil, in: .defaultClient
                        ) {
                            complete($0.map { $0 as? Bool == true })
                        }
                    }
                    if shown != false { return shown == true }
                } catch PageScriptError.replaced {
                    continue
                } catch {
                    guard isNavigating || webView.isLoading else { return false }
                }
            }
            let pause = min(.milliseconds(100), ContinuousClock.now.duration(to: deadline))
            guard pause > .zero else { return false }
            do { try await pauseBetweenTextProbes(pause) } catch { return false }
        }
        return false
    }

    // WebKit can keep a pending script's callback without keeping the page or its view alive.
    private func race<Value: Sendable>(
        within limit: Duration, _ operation: (@escaping @MainActor (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value?, Error>) in
            let finish = PageRaceFinish(continuation)
            let id = UUID()
            let deadline = Task { @MainActor [weak self] in
                try? await Task.sleep(for: limit)
                self?.raceEnds.removeValue(forKey: id)
                finish.resume(with: .success(nil))
            }
            raceEnds[id] = {
                deadline.cancel()
                finish.resume(with: .failure(PageScriptError.replaced))
            }
            operation { [weak self] outcome in
                deadline.cancel()
                self?.raceEnds.removeValue(forKey: id)
                finish.resume(with: outcome.map(Optional.some))
            }
        }
    }

    private func endRaces() {
        let ends = raceEnds.values
        raceEnds.removeAll()
        for end in ends { end() }
    }

    private func resumeWaiters() {
        isNavigating = false
        let waiters = loadWaiters.values
        loadWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func failed(_ error: Error, in navigation: WKNavigation? = nil) {
        let error = error as NSError
        guard error.code != NSURLErrorCancelled else { return cancelled(navigation) }
        failure = error.localizedDescription
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    private func recordStatus(of webView: WKWebView) {
        let entry = webView.backForwardList.currentItem
        if let response, response.url == webView.url {
            status = response.status
            rememberStatus(of: webView)
        } else {
            status = entry.flatMap { statuses.object(forKey: $0)?.intValue }
        }
        response = nil
    }

    private func rememberStatus(of webView: WKWebView) {
        guard let entry = webView.backForwardList.currentItem, entry.url == webView.url else { return }
        statuses.setObject(status.map { NSNumber(value: $0) }, forKey: entry)
    }

    // A move within one document, such as back to a fragment, reports no load ending, so its URL and loading state
    // settle it, and only while the navigation that was current when they changed is still the one awaited.
    private func settleWithinDocumentSoon() {
        let seen = awaited
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let seen, self.isNavigating, seen === self.awaited, !self.webView.isLoading
                else { return }
                self.resumeWaiters()
            }
        }
    }

    // A page restored from the back-forward cache with a request in flight ends in a cancel, never a finish. A cancel
    // that a later load caused leaves the wait to that load.
    private func cancelled(_ navigation: WKNavigation?) {
        guard let navigation, navigation === awaited, !webView.isLoading else { return }
        delegate?.pageDidChange(self)
        resumeWaiters()
    }
}

extension PageSurface: WKNavigationDelegate {
    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            response = (navigationResponse.response.url, (navigationResponse.response as? HTTPURLResponse)?.statusCode)
        }
        return .allow
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        endRaces()
        recordStatus(of: webView)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        failure = nil
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        failed(error, in: navigation)
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error
    ) {
        failed(error, in: navigation)
    }
}

extension PageSurface: WKUIDelegate {
    // A link that asks for a new window loads here, since a web pane has no windows of its own.
    public func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

// Resumes its continuation once, for whichever side of a race finishes first.
@MainActor
private final class PageRaceFinish<Value: Sendable> {
    private var continuation: CheckedContinuation<Value?, Error>?

    init(_ continuation: CheckedContinuation<Value?, Error>) {
        self.continuation = continuation
    }

    func resume(with outcome: Result<Value?, Error>) {
        continuation?.resume(with: outcome)
        continuation = nil
    }
}

// WebKit takes the click, so the pane around it never sees one: taking first responder is the pane's cue.
private final class PageWebView: WKWebView {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}

private enum PageEvalAnswer: Sendable {
    case json(String)
    case unencodable(String)

    init(_ result: Any?) {
        if let reason = (result as? [String: Any])?["unencodable"] as? String {
            self = .unencodable(reason)
        } else {
            self = .json(result as? String ?? "null")
        }
    }
}
