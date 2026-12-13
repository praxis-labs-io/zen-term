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

    // A page a script holds in a loop never answers, so its title falls back to the one WebKit last reported.
    private static let titleWait = Duration.seconds(2)

    private let webView: PageWebView
    private var pendingURL: URL?
    // Set from the call that starts a load, since WebKit reports `isLoading` only once the load begins.
    private var isNavigating = false
    private var navigation = 0
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observations: [NSKeyValueObservation] = []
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

    public override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.applicationNameForUserAgent = PageUserAgent.current
        configuration.userContentController.addUserScript(Self.hidesScrollbars)
        webView = PageWebView(frame: .zero, configuration: configuration)
        super.init()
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
                let seen = self.navigation
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.settleWithinDocument(seen) }
                }
            }
        }
        observations = [
            webView.observe(\.url, changeHandler: moved),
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
        navigation += 1
        failure = nil
        pendingURL = url
        isNavigating = true
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    public func goBack() {
        navigation += 1
        isNavigating = webView.goBack() != nil
    }

    public func goForward() {
        navigation += 1
        isNavigating = webView.goForward() != nil
    }

    public func reload() {
        if webView.url == nil, let pendingURL { return load(pendingURL) }
        navigation += 1
        failure = nil
        isNavigating = webView.reload() != nil
    }

    public func focus() { webView.window?.makeFirstResponder(webView) }

    public func end() {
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
        let shown = try? await race(within: Self.titleWait) {
            try await self.webView.evaluateJavaScript("document.title") as? String ?? ""
        }
        let title = shown.flatMap { $0.isEmpty ? nil : $0 } ?? self.title
        return PageLoad(url: url?.absoluteString, title: title, error: error)
    }

    /// The page's visible text, as its body's `innerText` reads. Throws `PageReadError.timedOut` when the page does
    /// not answer within `seconds`, as when a script holds it in a loop, and `.replaced` when a load replaces it first.
    public func text(within seconds: Double) async throws -> String {
        let value = try await race(within: .seconds(seconds)) {
            try await self.webView.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String ?? ""
        }
        guard let value else { throw PageReadError.timedOut(seconds) }
        return value
    }

    // A task group would wait for a script whose promise never settles, so the first to finish resumes alone.
    private func race<Value: Sendable>(
        within limit: Duration, _ operation: @escaping @MainActor () async throws -> Value
    ) async throws -> Value? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value?, Error>) in
            let finish = PageRaceFinish(continuation)
            let id = UUID()
            raceEnds[id] = { finish.resume(with: .failure(PageReadError.replaced)) }
            let deadline = Task { @MainActor [weak self] in
                try? await Task.sleep(for: limit)
                self?.raceEnds.removeValue(forKey: id)
                finish.resume(with: .success(nil))
            }
            Task { @MainActor [weak self] in
                let outcome: Result<Value?, Error>
                do { outcome = .success(try await operation()) } catch { outcome = .failure(error) }
                deadline.cancel()
                self?.raceEnds.removeValue(forKey: id)
                finish.resume(with: outcome)
            }
        }
    }

    private func endRaces() {
        let ends = raceEnds.values
        raceEnds.removeAll()
        for end in ends { end() }
    }

    // A move within one document, such as back to a fragment, reports no load ending, so its URL and loading state do.
    private func settleWithinDocument(_ seen: Int) {
        if isNavigating, seen == navigation, !webView.isLoading { resumeWaiters() }
    }

    private func resumeWaiters() {
        isNavigating = false
        let waiters = loadWaiters.values
        loadWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        guard error.code != NSURLErrorCancelled else { return }
        failure = error.localizedDescription
        delegate?.pageDidChange(self)
        resumeWaiters()
    }
}

extension PageSurface: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        endRaces()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        failure = nil
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        failed(error)
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error
    ) {
        failed(error)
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
