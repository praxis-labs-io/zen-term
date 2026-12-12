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

    private let webView: PageWebView
    private var pendingURL: URL?
    // Set from the call that starts a load, since WebKit reports `isLoading` only once the load begins.
    private var isNavigating = false
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observations: [NSKeyValueObservation] = []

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
        observations = [
            webView.observe(\.url, changeHandler: changed),
            webView.observe(\.title, changeHandler: changed),
            webView.observe(\.isLoading, changeHandler: changed),
            webView.observe(\.canGoBack, changeHandler: changed),
            webView.observe(\.canGoForward, changeHandler: changed),
        ]
    }

    /// Loads what was typed, as `PageAddress` reads it. False when it names nothing to load.
    @discardableResult
    public func load(_ typed: String, folder: URL? = nil) -> Bool {
        guard let url = PageAddress.url(from: typed, folder: folder) else { return false }
        load(url)
        return true
    }

    public func load(_ url: URL) {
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
        isNavigating = webView.goBack() != nil
    }

    public func goForward() {
        isNavigating = webView.goForward() != nil
    }

    public func reload() {
        failure = nil
        isNavigating = true
        webView.reload()
    }

    public func focus() { webView.window?.makeFirstResponder(webView) }

    public func end() {
        webView.stopLoading()
        resumeWaiters()
        observations.removeAll()
    }

    /// Waits for the page in flight to finish, at most `seconds`.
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
        let shown = try? await webView.evaluateJavaScript("document.title") as? String
        let title = shown.flatMap { $0.isEmpty ? nil : $0 } ?? self.title
        return PageLoad(url: url?.absoluteString, title: title, error: error)
    }

    /// The page's visible text, as its body's `innerText` reads.
    public func text() async throws -> String {
        let value = try await webView.evaluateJavaScript("document.body ? document.body.innerText : ''")
        return value as? String ?? ""
    }

    /// A PNG of the page as it shows.
    public func snapshot() async throws -> Data {
        let image = try await webView.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return png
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

// WebKit takes the click, so the pane around it never sees one: taking first responder is the pane's cue.
private final class PageWebView: WKWebView {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}
