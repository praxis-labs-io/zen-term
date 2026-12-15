import AppKit
import CryptoKit
import WebKit

/// What a web pane's page reports to its host.
@MainActor
public protocol PageSurfaceDelegate: AnyObject {
    /// The URL, title, loading state or history changed.
    func pageDidChange(_ page: PageSurface)
    /// The person clicked into the page, so its pane takes focus.
    func pageWantsFocus(_ page: PageSurface)
    /// A download saved its file, or failed.
    func page(_ page: PageSurface, ended download: PageDownloads.Item)
    /// Asks whether the person wants to save the named download from the given site.
    func page(_ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void)
    /// A load finished, so what the page shows is worth keeping.
    func pageDidFinishLoad(_ page: PageSurface)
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

/// A web pane's page: a WKWebView, its history and the reads an agent makes of it. The WKWebView is made the first
/// time `view` enters a window or a call reads the page, and a load asked for before then starts once it is.
@MainActor
public final class PageSurface: NSObject, ServedPage {
    public weak var delegate: PageSurfaceDelegate?
    /// Set for a page on another machine: its loopback loads go through the tunnel, and `url` is that machine's.
    public var tunnel: PageTunnel?
    public var view: NSView { frame }
    /// The address shown: the failed one while a failure covers the page.
    public var url: URL? { showing.url }
    /// The page's title, else what its address names. A failure covering the page shows no title of the page's.
    public var title: String {
        showing.title ?? servedFile?.lastPathComponent ?? url?.host() ?? url?.lastPathComponent ?? ""
    }
    // The page beneath any failure, which Back uncovers and which keeps its folders, favicon and saved address.
    private var pageURL: URL? { (downloadPageURL ?? made?.url).map { tunnel?.remote($0) ?? $0 } ?? pendingURL }
    private var showing: PageShown {
        PageShown(
            url: pageURL,
            title: made?.title.flatMap { $0.isEmpty ? nil : $0 }, status: loadedStatus,
            contentType: loadedContentType
        ).covered(by: failure)
    }
    public var isLoading: Bool { made?.isLoading ?? false }
    /// True when a failure covers a page that Back uncovers, as well as when WebKit has a page to go back to.
    public var canGoBack: Bool { coversCommittedPage || made?.canGoBack ?? false }
    public var canGoForward: Bool { made?.canGoForward ?? false }
    public var hasWebView: Bool { made != nil }
    /// True while the image `cover(with:scale:)` set still shows.
    public var isCovered: Bool { cover != nil }
    /// Why the last load failed, nil once a load starts or finishes.
    public private(set) var failure: PageFailure?
    /// The HTTP status of the main document shown, nil for one not loaded over http and while a failure covers it.
    public var status: Int? { showing.status }
    /// The MIME type the main document shown arrived as, such as `text/html`, nil when no response named one.
    public var contentType: String? { showing.contentType }
    /// The favicon of the site shown, nil until it is found, for a site with none, for a file, and under a failure.
    public var favicon: NSImage? { failure == nil ? loadedFavicon : nil }
    private var loadedStatus: Int?
    private var loadedContentType: String?
    private var loadedFavicon: NSImage?
    // A load that failed before it committed leaves the last committed page beneath the failure.
    private var failedBeforeCommit = false
    private var coversCommittedPage: Bool {
        failure != nil && failedBeforeCommit && made?.backForwardList.currentItem != nil
    }
    /// What the page has logged, kept across its loads.
    public internal(set) var console = PageConsole()
    /// The main-frame URLs WebKit reports the page going to, the machine's for a remote page, including one it could
    /// not load.
    public let visits = PageVisits()
    /// The files the page has downloaded into `downloadsFolder`.
    public private(set) var downloads = PageDownloads()
    public let downloadsFolder: URL
    /// The CSS variables a rendered Markdown file takes its colors, fonts and sizes from. Setting it restyles the page
    /// shown, without a reload.
    public var markdownTheme: [String: String] = [:] {
        didSet {
            guard markdownTheme != oldValue else { return }
            restyleMarkdown()
        }
    }

    // A page a script holds in a loop never answers, so its title falls back to the one WebKit last reported.
    private static let titleWait = Duration.seconds(2)
    var pauseBetweenTextProbes: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    private let frame = PageFrameView()
    private var made: PageWebView?
    private var webView: PageWebView { made ?? makeWebView() }
    private var deferredLoad: (url: URL, policy: PageDownloadPolicy)?
    private var deferredRestore:
        (
            state: Data?, url: URL, served: URL?, refused: @MainActor () -> Void
        )?
    // The state a restore holds until it applies, so a layout written while its folder is served first still keeps it.
    private var restoring: Data?
    private var coverLoading: Task<Void, Never>?
    private var cover: PageCoverView?
    private var coverTimeout: Task<Void, Never>?
    private var finishedBehindCover = false
    private var hasPainted = false
    private var hasEnded = false
    // The renderer is over 100 KB of source WebKit takes on every load, so only a load of a Markdown file carries it.
    private var carriesMarkdown = false
    private let folders: PageFolderServer?
    private let markdown: PageMarkdown?
    private let favicons: PageFavicons?
    private(set) var faviconLookup: Task<Void, Never>?
    // Each folder this page loaded a file from, and the URL that serves it.
    private var servedBases: [URL: URL] = [:]
    private var fileLoad: (id: UUID, folders: Set<URL>)?
    // A folder refused as missing or out of reach stays held while its failure shows, so its server says when it is back.
    private var refusedFolder: URL?
    private var pendingURL: URL?
    private var tunnelOpening: Task<Void, Never>?
    // Set from the call that starts a load, since WebKit reports `isLoading` only once the load begins.
    private var isNavigating = false
    // The navigation a load, reload or history move started, so its cancel is told from one a later load replaced.
    private var awaited: WKNavigation? {
        didSet {
            folderReloadScroll = nil
            folderReloadScrollCheck = nil
        }
    }
    private var folderReloadScroll: (navigation: WKNavigation, url: URL, offset: CGPoint)?
    private var folderReloadScrollCheck: WKNavigation?
    // A page restored from the back-forward cache commits with no response, so each history entry keeps its status.
    private var response: (url: URL?, status: Int?, contentType: String?)?
    private let statuses = NSMapTable<WKBackForwardListItem, NSNumber>.weakToStrongObjects()
    private let contentTypes = NSMapTable<WKBackForwardListItem, NSString>.weakToStrongObjects()
    private let historyIDs = NSMapTable<WKBackForwardListItem, NSUUID>.weakToStrongObjects()
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observations: [NSKeyValueObservation] = []
    // WebKit never answers a script whose document a load replaced, so a commit ends each race in flight.
    private var raceEnds: [UUID: () -> Void] = [:]

    private var committedURL: URL?
    private var downloadPageURL: URL?
    private var nativeDownloadRequest: (url: URL, policy: PageDownloadPolicy)?
    private var navigationDownloadPolicy = PageDownloadPolicy.confirm
    private var automaticDownloadResponse: URL?
    private var downloadRequests: [ObjectIdentifier: (url: URL?, policy: PageDownloadPolicy)] = [:]
    private var downloadConfirmations: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]
    private var downloading: [(download: WKDownload, id: Int, destination: PageDownloadDestinations.Reservation)] = []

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

    private static let collectsIconLinks = """
        return Array.from(document.querySelectorAll('link[rel][href]'), (link) => ({
            rel: link.getAttribute('rel'),
            url: link.href,
            sizes: link.getAttribute('sizes') || '',
            type: link.getAttribute('type') || '',
        }));
        """

    // The scrolling element is the root in standards mode and the body in quirks mode; each reads the viewport's width.
    private static let measuresWidths = """
        const scroller = document.scrollingElement || document.documentElement;
        return [scroller.scrollWidth, scroller.clientWidth];
        """

    private static let showsText = """
        const body = document.body;
        if (!body || !document.documentElement.checkVisibility()) return false;
        if (!body.checkVisibility() && getComputedStyle(body).display !== 'contents') return false;
        return body.innerText.includes(target);
        """

    // WebKit can apply its history offset after the DOM load event and before didFinish.
    private static let restoresReloadScroll = """
        await new Promise(resolve => {
            const listeners = new AbortController();
            const finish = () => {
                listeners.abort();
                delete globalThis.zenFinishReloadScroll;
                resolve();
            };
            const restore = () => window.scrollTo({ left, top, behavior: 'instant' });
            const atOffset = () => Math.abs(window.scrollX - left) < 1 && Math.abs(window.scrollY - top) < 1;
            let restoredEarly = false;
            const ready = () => {
                restore();
                restoredEarly = atOffset();
                if (restoredEarly) resolve();
            };
            globalThis.zenFinishReloadScroll = () => {
                if (!atOffset()) restore();
                finish();
            };
            for (const event of ['wheel', 'touchmove', 'pointerdown', 'keydown']) {
                window.addEventListener(event, event => {
                    if (event.isTrusted) finish();
                }, { capture: true, signal: listeners.signal });
            }
            window.addEventListener('load', () => {
                if (restoredEarly && !atOffset()) finish();
            }, { once: true, signal: listeners.signal });
            window.addEventListener('pagehide', finish, { once: true, signal: listeners.signal });
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', ready, { once: true, signal: listeners.signal });
            } else {
                ready();
            }
        });
        """

    // Follows the script's function, so a value that JSON cannot encode throws rather than answering null.
    private static let returnsJSON = """
        if (value === undefined) return 'null';
        let json;
        try { json = JSON.stringify(value); } catch (error) { return { unencodable: String(error.message) }; }
        if (json === undefined) return { unencodable: `it is a ${typeof value}.` };
        return json;
        """

    /// A page that saves its downloads in `downloadsFolder`, the user's Downloads folder unless given. `folders`
    /// serves the folder of a file the page loads; without one, a file loads as a file URL. With `markdown`, a
    /// Markdown file renders; without it, it shows as text. With `favicons`, a site's page finds its favicon.
    public init(
        downloadsFolder: URL? = nil, folders: PageFolderServer? = nil, markdown: PageMarkdown? = nil,
        favicons: PageFavicons? = nil
    ) {
        self.downloadsFolder =
            downloadsFolder ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")
        self.folders = folders
        self.markdown = markdown
        self.favicons = favicons
        super.init()
        frame.onWindow = { [weak self] in
            guard let self, !self.hasEnded else { return }
            _ = self.webView
        }
    }

    private func makeWebView() -> PageWebView {
        let configuration = WKWebViewConfiguration()
        if let machine = tunnel?.machine {
            var bytes = Array(SHA256.hash(data: Data("zen.page-store:\(machine)".utf8)).prefix(16))
            bytes[6] = bytes[6] & 0x0F | 0x80
            bytes[8] = bytes[8] & 0x3F | 0x80
            let id = UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        } else {
            configuration.websiteDataStore = .default()
        }
        configuration.applicationNameForUserAgent = PageUserAgent.current
        let scripts = configuration.userContentController
        addUserScripts(to: scripts)
        let relay = PageConsoleRelay()
        scripts.add(relay, contentWorld: .page, name: PageConsoleRelay.name)
        let paint = PagePaintRelay()
        scripts.add(paint, contentWorld: .defaultClient, name: PagePaintRelay.name)
        let webView = PageWebView(frame: frame.bounds, configuration: configuration)
        made = webView
        relay.page = self
        paint.page = self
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
                self.pageURL.map(self.visits.record)
                self.delegate?.pageDidChange(self)
                self.settleWithinDocumentSoon()
            }
        }
        let loadingChanged: @Sendable (Any, Any) -> Void = { [weak self] _, _ in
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
            webView.observe(\.isLoading, changeHandler: loadingChanged),
            webView.observe(\.canGoBack, changeHandler: changed),
            webView.observe(\.canGoForward, changeHandler: changed),
        ]
        frame.fill(with: webView, below: cover)
        startDeferredNavigation(in: webView)
        return webView
    }

    private func startDeferredNavigation(in webView: WKWebView) {
        guard coverLoading == nil else { return }
        if let (state, url, served, refused) = deferredRestore {
            deferredRestore = nil
            apply(state, else: url, served: served, refused: refused, in: webView)
        } else if let (url, policy) = deferredLoad {
            deferredLoad = nil
            start(URLRequest(url: url), in: webView, downloadPolicy: policy)
        }
    }

    private func addUserScripts(to scripts: WKUserContentController) {
        scripts.addUserScript(PageConsoleRelay.forwardsConsole)
        scripts.addUserScript(PagePaintRelay.reportsPaint)
        if carriesMarkdown, let markdown { scripts.addUserScript(markdown.userScript(theme: markdownTheme)) }
    }

    /// Whether the page's next document runs the Markdown renderer: only while it loads a Markdown file.
    public var carriesMarkdownRenderer: Bool {
        made?.configuration.userContentController.userScripts.contains { $0.source.contains(PageMarkdown.marker) }
            ?? false
    }

    private func carryMarkdown(for url: URL?) {
        let carries = markdown != nil && url.map(PageMarkdown.names) == true
        guard carries != carriesMarkdown, let made else { return }
        carriesMarkdown = carries
        let scripts = made.configuration.userContentController
        scripts.removeAllUserScripts()
        addUserScripts(to: scripts)
    }

    // WebKit reads a user script's source only when it adds it, so a new theme replaces the scripts for later loads.
    private func restyleMarkdown() {
        guard markdown != nil, let made else { return }
        let scripts = made.configuration.userContentController
        scripts.removeAllUserScripts()
        addUserScripts(to: scripts)
        made.callAsyncJavaScript(
            PageMarkdown.appliesTheme, arguments: ["values": markdownTheme], in: nil, in: PageMarkdown.world)
    }

    /// Loads what was typed, as `PageAddress` reads it, with a path on the tunnel's machine for a page on another
    /// machine. Throws, loading nothing, when it names nothing to load.
    public func load(_ typed: String, folder: URL? = nil) throws(PageAddress.Refusal) {
        load(try PageAddress.url(from: typed, folder: folder, local: tunnel == nil))
    }

    public func load(_ url: URL) { load(url, downloadPolicy: .automatic) }

    /// Loads the address the last load failed at again, asking before it saves a download, since a link may have
    /// started it.
    public func retryFailedLoad() {
        guard let url = failure?.url else { return }
        load(url, downloadPolicy: .confirm)
    }

    private func load(_ url: URL, downloadPolicy: PageDownloadPolicy) {
        fileLoad = nil
        restoring = nil
        pendingURL = url
        isNavigating = true
        clearFailure()
        if let made, coverLoading == nil {
            start(URLRequest(url: url), in: made, downloadPolicy: downloadPolicy)
        } else {
            deferredRestore = nil
            deferredLoad = (url, downloadPolicy)
        }
    }

    private func clearFailure() {
        guard failure != nil else { return }
        failure = nil
        if refusedFolder != nil {
            refusedFolder = nil
            releaseStaleFolderHolds()
        }
        delegate?.pageDidChange(self)
    }

    private func start(_ request: URLRequest, in webView: WKWebView, downloadPolicy: PageDownloadPolicy = .confirm) {
        guard let url = request.url else { return }
        fileLoad = nil
        awaited = nil
        nativeDownloadRequest = nil
        cancelTunnelOpening()
        if let tunnel, PageAddress.isLoopback(url) {
            open(request, through: tunnel, reloading: false, downloadPolicy: downloadPolicy)
        } else if url.isFileURL, let folders {
            webView.stopLoading()
            loadServed(url, from: folders, downloadPolicy: downloadPolicy)
        } else {
            loadRequest(request, in: webView, downloadPolicy: downloadPolicy)
        }
    }

    private func loadRequest(_ request: URLRequest, in webView: WKWebView, downloadPolicy: PageDownloadPolicy) {
        guard let requested = request.url else { return }
        let url = Self.webKitForm(of: requested)
        var request = request
        request.url = url
        nativeDownloadRequest = (url, downloadPolicy)
        if url.isFileURL {
            awaited = webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            awaited = webView.load(request)
        }
    }

    /// WebKit's opaque record of the page's history and scroll position, for `restore(_:else:refused:)` in a later
    /// launch. A page with no web view yet reports the state it was given.
    public var sessionState: Data? {
        guard tunnel == nil else { return nil }
        if let restoring { return restoring }
        return made?.interactionState as? Data
    }

    /// Restores the page and serves any folders its saved history holds.
    public func restore(
        _ savedState: Data?, else url: URL, serving savedFolders: [URL: URL] = [:],
        refused: @escaping @MainActor () -> Void = {}
    ) {
        fileLoad = nil
        cancelTunnelOpening()
        let state = tunnel == nil ? savedState : nil
        restoring = state
        clearFailure()
        pendingURL = url
        isNavigating = true
        deferredLoad = nil
        deferredRestore = nil
        let currentFolder = url.isFileURL ? Self.servingFolder(of: url, among: savedFolders.keys) : nil
        let folder = url.isFileURL ? currentFolder ?? Self.folder(of: url) : nil
        let requested = Set(state == nil ? [] : Array(savedFolders.keys)).union(folder.map { [$0] } ?? [])
        servedBases = savedFolders.filter { requested.contains($0.key) }
        guard let folders, !requested.isEmpty else { return restore(state, else: url, served: nil, refused: refused) }
        serve(requested, required: folder, from: folders) { [weak self] bases in
            guard let self else { return }
            let served = folder.flatMap { folder in
                bases[folder].map { Self.servedURL(of: url, in: folder, at: $0) }
            }
            let sameOrigins = savedFolders.allSatisfy { bases[$0.key] == $0.value }
            self.restore(sameOrigins ? state : nil, else: url, served: served, refused: refused)
        }
    }

    private func restore(_ state: Data?, else url: URL, served: URL?, refused: @escaping @MainActor () -> Void) {
        if let made, coverLoading == nil {
            apply(state, else: url, served: served, refused: refused, in: made)
        } else {
            deferredRestore = (state, url, served, refused)
        }
    }

    private func apply(
        _ state: Data?, else url: URL, served: URL?, refused: @MainActor () -> Void, in webView: WKWebView
    ) {
        awaited = nil
        restoring = nil
        if let state {
            webView.interactionState = state
            if let current = webView.backForwardList.currentItem {
                if served == nil
                    || servedBases.values.contains(where: {
                        (tunnel?.remote(current.url) ?? current.url).absoluteString.hasPrefix($0.absoluteString)
                    })
                {
                    pendingURL = current.url
                    return
                }
            } else {
                refused()
            }
        }
        if let served {
            loadServedURL(served, in: webView, downloadPolicy: .confirm)
        } else {
            start(URLRequest(url: url), in: webView)
        }
    }

    /// Folder origins registered for the current page and its history.
    public var servedFolders: [URL: URL] { servedBases }

    /// The file the page shows, whether loaded as a file URL or served from its folder, else nil.
    public var source: URL? { url.flatMap(file(showing:)) }

    /// The address a later launch loads when WebKit refuses `sessionState`: the file or URL of the page beneath any
    /// failure.
    public var savedAddress: URL? { pageURL.map { file(showing: $0) ?? $0 } }

    private func file(showing shown: URL) -> URL? { shown.isFileURL ? shown : servedFile(at: shown) }

    private var servedFile: URL? { url.flatMap(servedFile(at:)) }

    private func servedFile(at shown: URL) -> URL? {
        servedBases.lazy.compactMap { folder, base in Self.file(at: shown, under: base, in: folder) }.first
    }

    private static func folder(of file: URL) -> URL {
        file.hasDirectoryPath ? file : file.deletingLastPathComponent()
    }

    private static func servingFolder(of file: URL, among folders: Dictionary<URL, URL>.Keys) -> URL? {
        folders.filter { file.pathComponents.starts(with: $0.pathComponents) }
            .max { $0.pathComponents.count < $1.pathComponents.count }
    }

    private static func servedURL(of file: URL, in folder: URL, at base: URL) -> URL {
        file.pathComponents.dropFirst(folder.pathComponents.count).reduce(base) { url, component in
            url.appending(component: component)
        }
    }

    private func loadServed(_ file: URL, from folders: PageFolderServer, downloadPolicy: PageDownloadPolicy) {
        let folder = Self.folder(of: file)
        serve([folder], required: folder, from: folders) { [weak self] bases in
            guard let self, let base = bases[folder] else { return }
            let served = Self.servedURL(of: file, in: folder, at: base)
            self.loadServedURL(served, in: self.webView, downloadPolicy: downloadPolicy)
        }
    }

    private func loadServedURL(_ url: URL, in webView: WKWebView, downloadPolicy: PageDownloadPolicy) {
        if let tunnel {
            cancelTunnelOpening()
            open(URLRequest(url: url), through: tunnel, reloading: false, downloadPolicy: downloadPolicy)
        } else {
            loadRequest(URLRequest(url: url), in: webView, downloadPolicy: downloadPolicy)
        }
    }

    private func serve(
        _ requested: Set<URL>, required: URL?, from folders: PageFolderServer,
        then loads: @escaping @MainActor ([URL: URL]) -> Void
    ) {
        let load = UUID()
        fileLoad = (load, requested)
        Task { @MainActor [weak self] in
            guard let self, self.fileLoad?.id == load else { return }
            var bases: [URL: URL] = [:]
            for folder in requested {
                do {
                    let base = try await folders.serve(folder, on: self.tunnel?.machine, for: self)
                    guard self.fileLoad?.id == load else { return self.releaseStaleFolderHolds() }
                    bases[folder] = base
                } catch {
                    guard self.fileLoad?.id == load else { return self.releaseStaleFolderHolds() }
                    guard folder == required else { continue }
                    self.fileLoad = nil
                    self.refusedFolder = folder
                    self.uncover()
                    self.failedBeforeCommit = true
                    self.failure = PageFailure(
                        url: self.pendingURL, code: nil,
                        message: "ZenTerm Server could not serve \(folder.path): \(error.localizedDescription)",
                        missing: self.missing(after: error))
                    self.delegate?.pageDidChange(self)
                    self.resumeWaiters()
                    self.keepServedInHistory()
                    return
                }
            }
            self.fileLoad = nil
            self.servedBases = self.servedBases.filter { !requested.contains($0.key) }
            self.servedBases.merge(bases) { _, new in new }
            self.releaseStaleFolderHolds()
            loads(bases)
        }
    }

    private func releaseStaleFolderHolds() {
        let awaited = failure?.missing.flatMap { $0 == .file ? nil : refusedFolder }
        let held = Set(servedBases.keys).union(fileLoad?.folders ?? []).union([awaited].compactMap { $0 })
        folders?.keep(held, for: self)
    }

    // A folder stays served while the page shows or can go back or forward to one of its files.
    private func keepServedInHistory() {
        guard let made else { return releaseStaleFolderHolds() }
        let list = made.backForwardList
        let local = (list.backList + list.forwardList).map(\.url) + downloadRequests.values.compactMap(\.url)
        let needed = [pageURL].compactMap { $0 } + local.map { tunnel?.remote($0) ?? $0 }
        servedBases = servedBases.filter { _, base in
            needed.contains { $0.absoluteString.hasPrefix(base.absoluteString) }
        }
        releaseStaleFolderHolds()
    }

    /// Reloads the page when it shows a file in `folder` and restores its current scroll offset.
    public func servedFolderChanged(_ folder: URL) {
        guard !hasEnded, fileLoad == nil, coverLoading == nil, !coversCommittedPage, let made,
            let base = servedBases[folder], let shown = made.url,
            (tunnel?.remote(shown) ?? shown).absoluteString.hasPrefix(base.absoluteString)
        else { return }
        if let scroll = folderReloadScroll, scroll.url == shown {
            reload(preservingScroll: scroll.offset)
            return
        }
        let wasLoading = isNavigating || made.isLoading
        let previous = awaited
        Task { [weak self, weak made] in
            guard let self, let made else { return }
            let coordinates: [Double]
            do {
                coordinates =
                    try await self.race(within: .milliseconds(250)) { complete in
                        made.callAsyncJavaScript(
                            "return [window.scrollX, window.scrollY]", arguments: [:], in: nil, in: .defaultClient
                        ) {
                            complete($0.map { $0 as? [Double] ?? [] })
                        }
                    } ?? []
            } catch PageScriptError.replaced {
                return
            } catch {
                coordinates = []
            }
            guard !self.hasEnded, self.fileLoad == nil, self.coverLoading == nil,
                self.tunnelOpening == nil, let current = made.url
            else { return }
            if current != shown {
                if current.absoluteString.prefix(while: { $0 != "#" })
                    == shown.absoluteString.prefix(while: { $0 != "#" })
                {
                    self.servedFolderChanged(folder)
                }
                return
            }
            guard self.awaited === previous, wasLoading || (!self.isNavigating && !made.isLoading) else { return }
            let offset = coordinates.count == 2 ? CGPoint(x: coordinates[0], y: coordinates[1]) : nil
            self.reload(preservingScroll: offset)
        }
    }

    private func missing(after refusal: Error) -> PageFailure.Missing? {
        switch refusal as? PageFolderRefusal {
        case .missing?: .folder
        case .unreachable?: tunnel.map { .machine($0.machine) }
        case nil: nil
        }
    }

    // The folder server answers 404 for a file its folder no longer holds, and that page loads.
    private var missingServedFile: PageFailure? {
        guard loadedStatus == 404, let file = pageURL.flatMap(servedFile(at:)) else { return nil }
        return PageFailure(url: file, code: nil, message: "No file at \(file.path).", missing: .file)
    }

    /// Loads the failed file again once its folder, missing or out of reach when the page asked, is served.
    public func servedFolderReturned(_ folder: URL) {
        guard !hasEnded, fileLoad == nil, let missing = failure?.missing, missing != .file else { return }
        retryFailedLoad()
    }

    /// Loads the file the page shows at `folder`'s new `base`, since the page's URL went with the old one.
    public func servedFolderMoved(_ folder: URL, to base: URL) {
        guard !hasEnded, let old = servedBases[folder], old != base else { return }
        servedBases[folder] = base
        guard fileLoad == nil, let shown = pageURL, let file = Self.file(at: shown, under: old, in: folder) else {
            return
        }
        clearFailure()
        isNavigating = true
        let served = Self.servedURL(of: file, in: folder, at: base)
        loadServedURL(served, in: webView, downloadPolicy: .confirm)
    }

    nonisolated static func file(at url: URL, under base: URL, in folder: URL) -> URL? {
        let shown = url.absoluteString
        guard shown.hasPrefix(base.absoluteString) else { return nil }
        let rest = shown.dropFirst(base.absoluteString.count).prefix { $0 != "?" && $0 != "#" }
        guard let path = String(rest).removingPercentEncoding, !path.hasPrefix("/"), !path.contains("\0")
        else { return nil }
        let components = path.split(separator: "/")
        guard components.allSatisfy({ $0 != "." && $0 != ".." }) else { return nil }
        return components.reduce(folder) { $0.appending(component: String($1)) }
    }

    /// The back and forward list with the page showing, newest first. Empty before the first load commits. A failure
    /// that covers the last committed page shows in its place, so that page is one back.
    public var history: [PageHistoryEntry] {
        guard let list = made?.backForwardList, let current = list.currentItem else { return [] }
        let covered = coversCommittedPage
        let items =
            list.forwardList.enumerated().map { ($0.offset + 1, $0.element) }.reversed()
            + [(0, current)]
            + list.backList.reversed().enumerated().map { (-$0.offset - 1, $0.element) }
        return items.map { place, item in
            let offset = covered && place <= 0 ? place - 1 : place
            let shown = tunnel?.remote(item.url) ?? item.url
            let id = historyIDs.object(forKey: item) ?? NSUUID()
            historyIDs.setObject(id, forKey: item)
            let file = self.file(showing: shown)
            let site = PageFavicons.site(of: shown, showing: file, on: tunnel?.machine)
            return PageHistoryEntry(
                id: id as UUID, offset: offset, url: shown, title: item.title ?? "", file: file,
                contentType: contentTypes.object(forKey: item) as String?,
                favicon: site.flatMap { favicons?.cached(for: $0) })
        }
    }

    /// Moves to the history entry with `id` if it is still in the back or forward list.
    public func goToHistoryEntry(_ id: UUID) {
        guard let made else { return }
        let list = made.backForwardList
        if coversCommittedPage, let current = list.currentItem, historyIDs.object(forKey: current) as UUID? == id {
            return clearFailure()
        }
        guard
            let item = (list.backList + list.forwardList).first(where: {
                historyIDs.object(forKey: $0) as UUID? == id
            })
        else { return }
        cancelTunnelOpening()
        awaited = made.go(to: item)
        isNavigating = awaited != nil
        clearFailure()
    }

    @discardableResult
    public func goBack() -> Bool {
        if coversCommittedPage {
            clearFailure()
            return true
        }
        guard let navigation = webView.goBack() else { return false }
        cancelTunnelOpening()
        awaited = navigation
        isNavigating = true
        clearFailure()
        return true
    }

    @discardableResult
    public func goForward() -> Bool {
        guard let navigation = webView.goForward() else { return false }
        cancelTunnelOpening()
        awaited = navigation
        isNavigating = true
        clearFailure()
        return true
    }

    /// A page on another machine asks its tunnel again first, since the forward ends with the machine's login. A site
    /// found to have no favicon is asked again. After a failed load it retries the failed address.
    public func reload() {
        guard failure?.url == nil else { return retryFailedLoad() }
        reload(preservingScroll: nil)
    }

    private func reload(preservingScroll offset: CGPoint?) {
        guard coverLoading == nil else { return }
        guard let made else {
            _ = webView
            return
        }
        clearFailure()
        isNavigating = true
        awaited = nil
        if let favicons, let site = faviconSite { favicons.forgetMiss(for: site) }
        if let tunnel, let url, PageAddress.isLoopback(url) {
            cancelTunnelOpening()
            open(URLRequest(url: url), through: tunnel, reloading: true, preservingScroll: offset)
        } else if made.url == nil, let pendingURL {
            start(URLRequest(url: pendingURL), in: made)
        } else {
            awaited = made.reload()
            if let awaited, let url = made.url, let offset { folderReloadScroll = (awaited, url, offset) }
        }
    }

    private func cancelTunnelOpening() {
        tunnelOpening?.cancel()
        tunnelOpening = nil
    }

    private func open(
        _ request: URLRequest, through tunnel: PageTunnel, reloading: Bool,
        downloadPolicy: PageDownloadPolicy = .confirm, preservingScroll offset: CGPoint? = nil
    ) {
        guard let url = request.url else { return }
        awaited = nil
        made?.stopLoading()
        tunnelOpening = Task { [weak self] in
            do {
                let local = Self.webKitForm(of: try await tunnel.open(url))
                guard let self, !Task.isCancelled else { return }
                self.tunnelOpening = nil
                if reloading, local == self.webView.url {
                    self.awaited = self.webView.reload()
                } else {
                    var forwarded = request
                    forwarded.url = local
                    self.loadRequest(forwarded, in: self.webView, downloadPolicy: downloadPolicy)
                }
                if let navigation = self.awaited, let offset { self.folderReloadScroll = (navigation, local, offset) }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.tunnelOpening = nil
                self.failed(error, at: url)
            }
        }
    }

    /// Does nothing while a failure covers the page, so keys never reach a page the person cannot see.
    public func focus() {
        guard let made, failure == nil else { return }
        made.window?.makeFirstResponder(made)
    }

    public func end() {
        hasEnded = true
        folderReloadScroll = nil
        folderReloadScrollCheck = nil
        fileLoad = nil
        servedBases.removeAll()
        folders?.keep([], for: self)
        coverLoading?.cancel()
        coverLoading = nil
        coverTimeout?.cancel()
        coverTimeout = nil
        made?.configuration.userContentController.removeAllScriptMessageHandlers()
        made?.stopLoading()
        cancelTunnelOpening()
        faviconLookup?.cancel()
        tunnel?.close()
        visits.end()
        for (download, _, destination) in downloading {
            download.delegate = nil
            download.cancel { _ in
                Task { await PageDownloadDestinations.shared.release(destination) }
            }
        }
        downloading.removeAll()
        downloadRequests.removeAll()
        for confirmation in downloadConfirmations.values { confirmation.resume(returning: false) }
        downloadConfirmations.removeAll()
        resumeWaiters()
        endRaces()
        observations.removeAll()
    }

    /// Reads the cached image before starting a pending restore or load.
    public func prepareCover(reading image: @escaping @MainActor () async -> (image: CGImage, scale: CGFloat)?) {
        coverLoading = Task { [weak self] in
            let cached = await image()
            guard let self, !Task.isCancelled else { return }
            self.coverLoading = nil
            if let cached { self.cover(with: cached.image, scale: cached.scale) }
            if let made = self.made { self.startDeferredNavigation(in: made) }
        }
    }

    public func waitForCover() async { await coverLoading?.value }

    /// Shows `image`, at `scale` pixels per point from the top left and never stretched, until the page first paints
    /// or WebKit finishes without reporting a paint. Does nothing once the page has painted.
    public func cover(with image: CGImage, scale: CGFloat) {
        guard !hasPainted, cover == nil, scale > 0 else { return }
        let cover = PageCoverView(image, scale: scale)
        cover.frame = frame.bounds
        cover.autoresizingMask = [.width, .height]
        frame.addSubview(cover)
        self.cover = cover
    }

    func uncover() {
        hasPainted = true
        cover?.removeFromSuperview()
        cover = nil
        coverTimeout?.cancel()
        coverTimeout = nil
        if finishedBehindCover {
            finishedBehindCover = false
            delegate?.pageDidFinishLoad(self)
        }
    }

    /// What the page shows, with its pixels per point. Nil when it shows in no window, is still covered, or WebKit
    /// cannot draw it.
    public func drawnImage() async -> (image: CGImage, scale: CGFloat)? {
        guard !hasEnded, let made, made.window != nil, cover == nil, made.bounds.width > 0, made.bounds.height > 0,
            let shown = try? await made.takeSnapshot(configuration: nil), shown.size.width > 0,
            let image = shown.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        return (image, CGFloat(image.width) / shown.size.width)
    }

    /// Waits for the page in flight to finish, at most `seconds`, then reads its title, at most 2 seconds more.
    public func settled(within seconds: Double) async -> PageLoad {
        let webView = webView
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
        let stillLoading =
            isNavigating || webView.isLoading ? "The page was still loading after \(Int(seconds)) seconds." : nil
        let shown: String? =
            failure != nil
            ? nil
            : try? await race(within: Self.titleWait) { complete in
                webView.evaluateJavaScript("document.title", in: nil, in: .page) {
                    complete($0.map { $0 as? String ?? "" })
                }
            }
        let error = failure?.message ?? stillLoading
        let title = failure == nil ? shown.flatMap { $0.isEmpty ? nil : $0 } ?? self.title : self.title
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
            let remote = URL(string: url).flatMap { local in tunnel?.remote(local).absoluteString } ?? url
            return PageLink(text: text, url: remote)
        }
    }

    /// The document's width past the viewport's, in CSS pixels, nil when it fits. Throws `PageScriptError.timedOut`
    /// past `seconds`.
    public func sidewaysOverflow(within seconds: Double) async throws -> PageOverflow? {
        let measured: [Int]? = try await race(within: .seconds(seconds)) { complete in
            webView.callAsyncJavaScript(
                Self.measuresWidths, arguments: [:], in: nil, in: .defaultClient
            ) {
                complete($0.map { $0 as? [Int] ?? [] })
            }
        }
        guard let measured else { throw PageScriptError.timedOut(seconds) }
        guard measured.count == 2, measured[0] > measured[1] else { return nil }
        return PageOverflow(documentWidth: measured[0], viewportWidth: measured[1])
    }

    /// Waits until the page's visible text contains `text`, at most `seconds`, across loads that replace the
    /// document. False at the deadline, and once a failed load covers the page.
    public func waitForText(_ text: String, within seconds: Double) async -> Bool {
        guard seconds > 0, !Task.isCancelled else { return false }
        let webView = webView
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !Task.isCancelled, failure == nil {
            if !isNavigating, !webView.isLoading {
                do {
                    let shown: Bool? = try await race(within: ContinuousClock.now.duration(to: deadline)) { complete in
                        webView.callAsyncJavaScript(
                            Self.showsText, arguments: ["target": text], in: nil, in: .defaultClient
                        ) {
                            complete($0.map { $0 as? Bool == true })
                        }
                    }
                    if shown != false { return shown == true && failure == nil }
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

    private func failed(
        _ error: Error, in navigation: WKNavigation? = nil, at requested: URL? = nil, beforeCommit: Bool = true
    ) {
        guard fileLoad == nil, tunnelOpening == nil else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        if folderReloadScroll?.navigation === navigation { folderReloadScroll = nil }
        if folderReloadScrollCheck === navigation { folderReloadScrollCheck = nil }
        let error = error as NSError
        guard !Self.becameDownload(error) else { return }
        guard error.code != NSURLErrorCancelled else { return cancelled(navigation) }
        uncover()
        guard !Self.handedToPlugIn(error) else {
            delegate?.pageDidChange(self)
            return resumeWaiters()
        }
        let shown =
            (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        let failed = (requested ?? shown.map { tunnel?.remote($0) ?? $0 }).map { servedFile(at: $0) ?? $0 }
        let code = error.domain == NSURLErrorDomain ? URLError.Code(rawValue: error.code) : nil
        failedBeforeCommit = beforeCommit
        failure = PageFailure(url: failed ?? pendingURL, code: code, message: error.localizedDescription)
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    private func recordStatus(of webView: WKWebView) {
        let entry = webView.backForwardList.currentItem
        if let response, response.url == webView.url {
            loadedStatus = response.status
            loadedContentType = response.contentType
            rememberStatus(of: webView)
        } else {
            loadedStatus = entry.flatMap { statuses.object(forKey: $0)?.intValue }
            loadedContentType = entry.flatMap { contentTypes.object(forKey: $0) as String? }
        }
        response = nil
    }

    private var faviconSite: String? {
        pageURL.flatMap { PageFavicons.site(of: $0, showing: file(showing: $0), on: tunnel?.machine) }
    }

    private func show(favicon: NSImage?) {
        guard favicon !== loadedFavicon else { return }
        loadedFavicon = favicon
        delegate?.pageDidChange(self)
    }

    private func findFavicon(shownAt local: URL?) {
        faviconLookup?.cancel()
        guard let favicons, let site = faviconSite, let local else { return }
        faviconLookup = Task { [weak self] in
            let icon = await favicons.icon(
                for: site, at: local,
                isCurrent: { [weak self] in self?.faviconSite == site && self?.hasEnded == false },
                resolve: { [weak self] url in
                    guard let self, !self.hasEnded, self.faviconSite == site else { return nil }
                    guard let tunnel = self.tunnel, PageAddress.isLoopback(url), !tunnel.carries(url) else {
                        return url
                    }
                    guard let forwarded = try? await tunnel.open(url), tunnel.carries(forwarded) else { return nil }
                    return forwarded
                }
            ) { await self?.iconLinks() ?? [] }
            guard let self, !Task.isCancelled, self.faviconSite == site else { return }
            self.show(favicon: icon)
        }
    }

    private func iconLinks() async -> [PageIconLink] {
        let found: [[String: String]]? = try? await race(within: Self.titleWait) { complete in
            webView.callAsyncJavaScript(Self.collectsIconLinks, arguments: [:], in: nil, in: .defaultClient) {
                complete($0.map { $0 as? [[String: String]] ?? [] })
            }
        }
        return (found ?? []).compactMap { link in
            guard let rel = link["rel"], let url = link["url"].flatMap(URL.init(string:)) else { return nil }
            return PageIconLink(rel: rel, url: url, sizes: link["sizes"] ?? "", type: link["type"] ?? "")
        }
    }

    private func rememberStatus(of webView: WKWebView) {
        guard let entry = webView.backForwardList.currentItem, entry.url == webView.url else { return }
        statuses.setObject(loadedStatus.map { NSNumber(value: $0) }, forKey: entry)
        contentTypes.setObject(loadedContentType.map { $0 as NSString }, forKey: entry)
    }

    // A move within one document, such as back to a fragment, reports no load ending, so its URL and loading state
    // settle it, and only while the navigation that was current when they changed is still the one awaited.
    private func settleWithinDocumentSoon() {
        let seen = awaited
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let seen, self.isNavigating, seen === self.awaited, self.made?.isLoading != true
                else { return }
                self.resumeWaiters()
            }
        }
    }

    // A page restored from the back-forward cache with a request in flight ends in a cancel, never a finish. A cancel
    // that a later load caused leaves the wait to that load.
    private func cancelled(_ navigation: WKNavigation?) {
        guard let navigation, navigation === awaited, made?.isLoading != true else { return }
        uncover()
        delegate?.pageDidChange(self)
        resumeWaiters()
    }
}

extension PageSurface: WKNavigationDelegate {
    // WebKit can pass a nil source frame or request despite nonnull, and bridging that nil to URLRequest traps.
    private static func sourceFrame(of navigationAction: WKNavigationAction) -> WKFrameInfo? {
        navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
    }

    private static func sourceURL(of navigationAction: WKNavigationAction) -> URL? {
        navigationAction.value(forKeyPath: "sourceFrame.request.URL") as? URL
    }

    // WebKit reports a navigation in this form, so the app's own load matches what the delegate sees.
    private static func webKitForm(of url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else { return url }
        parts.scheme = scheme
        parts.percentEncodedHost = parts.percentEncodedHost?.lowercased()
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.url ?? url
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        let mainFrame = navigationAction.targetFrame?.isMainFrame != false
        let url = navigationAction.request.url
        let native = nativeDownloadRequest.flatMap { $0.url == url ? $0.policy : nil }
        let sourceFrame = Self.sourceFrame(of: navigationAction)
        let remainsBlocked = navigationDownloadPolicy == .block && navigationAction.navigationType == .other
        let policy = PageDownloadPolicy(
            sourceIsMain: (sourceFrame?.isMainFrame ?? (native != nil)) && native != .block
                && (native != nil || !remainsBlocked),
            targetIsMain: mainFrame, requestedByApp: native == .automatic)
        if mainFrame { nativeDownloadRequest = nil }
        if navigationAction.shouldPerformDownload { return policy == .block ? .cancel : .download }
        if mainFrame {
            navigationDownloadPolicy = policy
            carryMarkdown(for: url)
        }
        guard let tunnel, mainFrame, let url, PageAddress.isLoopback(url), native == nil
        else { return .allow }
        let source = Self.sourceURL(of: navigationAction) ?? (sourceFrame?.isMainFrame == true ? webView.url : nil)
        let defaultPort = url.scheme == "https" ? 443 : 80
        let sameOrigin =
            source?.scheme == url.scheme && source?.host() == url.host()
            && (source?.port ?? defaultPort) == (url.port ?? defaultPort)
        if tunnel.carries(url),
            sameOrigin || navigationAction.navigationType == .backForward || navigationAction.navigationType == .reload
        {
            return .allow
        }
        restoring = nil
        clearFailure()
        pendingURL = url
        isNavigating = true
        start(navigationAction.request, in: webView, downloadPolicy: policy)
        return .cancel
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            let answer = navigationResponse.response
            response = (answer.url, (answer as? HTTPURLResponse)?.statusCode, answer.mimeType)
            carryMarkdown(for: answer.url)
        }
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")
        let attachment = disposition?.lowercased().hasPrefix("attachment") == true
        guard !navigationResponse.canShowMIMEType || attachment else { return .allow }
        guard navigationResponse.isForMainFrame else { return .cancel }
        guard navigationDownloadPolicy != .block else {
            navigationDownloadPolicy = .confirm
            preservePageForDownload()
            return .cancel
        }
        automaticDownloadResponse = navigationDownloadPolicy == .automatic ? navigationResponse.response.url : nil
        return .download
    }

    public func webView(
        _ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload
    ) {
        adopt(download, policy: .confirm)
    }

    public func webView(
        _ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
    ) {
        let automatic =
            automaticDownloadResponse != nil
            && navigationResponse.response.url == automaticDownloadResponse
        automaticDownloadResponse = nil
        adopt(download, policy: automatic ? .automatic : .confirm)
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard tunnelOpening == nil else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        if let scroll = folderReloadScroll, scroll.navigation === navigation, webView.url == scroll.url {
            folderReloadScrollCheck = scroll.navigation
            webView.callAsyncJavaScript(
                Self.restoresReloadScroll,
                arguments: ["left": scroll.offset.x, "top": scroll.offset.y], in: nil, in: .defaultClient
            ) { [weak self] _ in
                if self?.folderReloadScroll?.navigation === scroll.navigation { self?.folderReloadScroll = nil }
            }
        } else {
            folderReloadScroll = nil
            folderReloadScrollCheck = nil
        }
        downloadPageURL = nil
        nativeDownloadRequest = nil
        navigationDownloadPolicy = .confirm
        automaticDownloadResponse = nil
        committedURL = webView.url
        clearFailure()
        finishedBehindCover = false
        coverTimeout?.cancel()
        coverTimeout = nil
        endRaces()
        recordStatus(of: webView)
        if let missing = missingServedFile {
            failedBeforeCommit = false
            failure = missing
            delegate?.pageDidChange(self)
        }
        keepServedInHistory()
        show(favicon: faviconSite.flatMap { favicons?.cached(for: $0) })
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard fileLoad == nil, tunnelOpening == nil else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        if let folderReloadScrollCheck, folderReloadScrollCheck === navigation {
            self.folderReloadScrollCheck = nil
            webView.evaluateJavaScript("globalThis.zenFinishReloadScroll?.()", in: nil, in: .defaultClient) { _ in }
        }
        failure = missingServedFile
        if cover != nil, webView.window?.isVisible == true {
            finishedBehindCover = true
            coverTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.uncover()
            }
        } else {
            uncover()
            delegate?.pageDidFinishLoad(self)
        }
        findFavicon(shownAt: webView.url)
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        failed(error, in: navigation, beforeCommit: false)
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error
    ) {
        failed(error, in: navigation)
    }
}

extension PageSurface: WKDownloadDelegate {
    public func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        let id = ObjectIdentifier(download)
        guard let request = downloadRequests[id], !hasEnded else { return nil }
        if request.policy == .confirm {
            let site = response.url?.host() ?? committedURL?.host() ?? "this Mac"
            let confirmed = await confirmDownload(id, name: PageDownloads.fileName(suggestedFilename), from: site)
            guard confirmed, !hasEnded else {
                _ = release(download)
                return nil
            }
        }
        let destinations = PageDownloadDestinations.shared
        switch await destinations.reserve(suggestedFilename, in: downloadsFolder, downloads: downloads) {
        case .success(let reservation):
            guard !hasEnded else {
                await destinations.release(reservation)
                return nil
            }
            downloading.append((download, downloads.start(reservation.file), reservation))
            return reservation.file
        case .failure(let refusal):
            guard !hasEnded else { return nil }
            _ = release(download)
            let id = downloads.start(refusal.file)
            if let item = downloads.end(id, failure: refusal.reason) { delegate?.page(self, ended: item) }
            return nil
        }
    }

    public func downloadDidFinish(_ download: WKDownload) {
        guard let (id, destination) = release(download) else { return }
        let origin = download.originalRequest?.url
        Task { [weak self] in
            await PageDownloadDestinations.shared.finish(destination, from: origin)
            guard let self, let item = self.downloads.end(id) else { return }
            self.delegate?.page(self, ended: item)
        }
    }

    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadFailed(download, reason: error.localizedDescription)
    }
}

extension PageSurface {
    // WebKit ends the navigation that turned into a download with this error, though the page it was on stays.
    fileprivate static func becameDownload(_ error: NSError) -> Bool {
        error.domain == "WebKitErrorDomain" && error.code == frameLoadInterruptedByPolicyChange
    }

    // WebKit's legacy error, which WKError does not name.
    private static let frameLoadInterruptedByPolicyChange = 102

    // WebKit ends a load it hands to its media player with this error while the media plays.
    fileprivate static func handedToPlugIn(_ error: NSError) -> Bool {
        error.domain == "WebKitErrorDomain" && error.code == plugInHandledLoad
    }

    private static let plugInHandledLoad = 204

    private func adopt(_ download: WKDownload, policy: PageDownloadPolicy) {
        guard !hasEnded else { return download.cancel(nil) }
        downloadRequests[ObjectIdentifier(download)] = (download.originalRequest?.url, policy)
        download.delegate = self
        preservePageForDownload()
    }

    private func preservePageForDownload() {
        downloadPageURL = committedURL
        keepServedInHistory()
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    private func confirmDownload(_ id: ObjectIdentifier, name: String, from site: String) async -> Bool {
        guard let delegate else { return false }
        return await withCheckedContinuation { answer in
            downloadConfirmations[id] = answer
            delegate.page(self, confirmDownload: name, from: site) { [weak self] confirmed in
                self?.downloadConfirmations.removeValue(forKey: id)?.resume(returning: confirmed)
            }
        }
    }

    private func release(_ download: WKDownload) -> (Int, PageDownloadDestinations.Reservation)? {
        let id = ObjectIdentifier(download)
        downloadRequests.removeValue(forKey: id)
        downloadConfirmations.removeValue(forKey: id)?.resume(returning: false)
        keepServedInHistory()
        guard let index = downloading.firstIndex(where: { $0.download === download }) else { return nil }
        let record = downloading.remove(at: index)
        return (record.id, record.destination)
    }

    private func downloadFailed(_ download: WKDownload, reason: String) {
        guard let (id, destination) = release(download) else { return }
        Task { await PageDownloadDestinations.shared.release(destination) }
        if let item = downloads.end(id, failure: reason) { delegate?.page(self, ended: item) }
    }
}

extension PageSurface: WKUIDelegate {
    // A link that asks for a new window loads here, since a web pane has no windows of its own.
    public func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            let policy: PageDownloadPolicy = navigationAction.sourceFrame.isMainFrame ? .confirm : .block
            loadRequest(navigationAction.request, in: webView, downloadPolicy: policy)
        }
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
