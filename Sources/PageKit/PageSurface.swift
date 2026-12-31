import AppKit
import ControlProtocol
import WebKit
import ZenTermCore

/// A page: a WKWebView, its history and the reads an agent makes of it. The WKWebView is made the first
/// time `view` enters a window or a call reads the page, and a load asked for before then starts once it is.
@MainActor
public final class PageSurface: NSObject, ServedPage {
    public weak var delegate: PageSurfaceDelegate?
    /// Set for a page on another machine: its loopback loads go through the tunnel, and `url` is that machine's.
    public var tunnel: PageTunnel?
    public var view: NSView { frame }
    /// The address shown: the failed one while a failure covers the page.
    public var url: URL? { showing.url }
    /// The page's title, else what its address names, empty for a blank page. A failure covering the page shows no title of the page's.
    public var title: String {
        showing.name(servedFrom: servedFile)
    }
    // The page beneath any failure, which Back uncovers and which keeps its folders, favicon and saved address.
    var pageURL: URL? {
        (downloadSaver.keptPageURL ?? made?.url).map { tunnel?.remote($0) ?? $0 } ?? pendingURL
    }
    private var showing: PageShown {
        PageShown(
            url: pageURL,
            title: made?.title, status: records.status,
            contentType: records.contentType
        ).covered(by: failure)
    }
    public var isLoading: Bool { made?.isLoading ?? false }
    /// True when a failure covers a page that Back uncovers, as well as when WebKit has a page to go back to.
    public var canGoBack: Bool { coversCommittedPage || made?.canGoBack ?? false }
    public var canGoForward: Bool { made?.canGoForward ?? false }
    public var hasWebView: Bool { made != nil }
    /// True while the image `cover(with:scale:)` set still shows.
    public var isCovered: Bool { cover.view != nil }
    /// Why the last load failed, nil once a load starts or finishes.
    public internal(set) var failure: PageFailure?
    /// The HTTP status of the main document shown, nil for one not loaded over http and while a failure covers it.
    public var status: Int? { showing.status }
    /// The MIME type the main document shown arrived as, such as `text/html`, nil when no response named one.
    public var contentType: String? { showing.contentType }
    /// The favicon of the site shown, nil until it is found, for a site with none, for a file, and under a failure.
    public var favicon: NSImage? { failure == nil ? faviconFinder.icon : nil }
    // A load that failed before it committed leaves the last committed page beneath the failure.
    private var failedBeforeCommit = false
    var coversCommittedPage: Bool {
        failure != nil && failedBeforeCommit && made?.backForwardList.currentItem != nil
    }
    /// What the page has logged, kept across its loads.
    public internal(set) var console = PageConsoleLog(entries: [], lastSeq: 0)
    /// The main-frame URLs WebKit reports the page going to, the machine's for a remote page, including one it could
    /// not load.
    public let visits = PageVisits()
    /// Waiters for JSON messages sent by `window.zen.send(value)` on this page.
    public let messages = PageMessages()
    /// The files the page has downloaded into `downloadsFolder`.
    public var downloads: PageDownloads { downloadSaver.downloads }
    public let downloadsFolder: URL
    /// The `--zen-*` CSS variables a page under a served folder, or a rendered Markdown file, takes its colors, fonts
    /// and sizes from. Setting it restyles the page shown, without a reload.
    public var theme: [String: String] {
        get { userScripts.theme }
        set { userScripts.restyle(newValue, in: made) }
    }

    var pauseBetweenTextProbes: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    let frame = PageFrameView()
    private(set) var made: PageWebView?
    var webView: PageWebView { made ?? makeWebView() }
    var reads: PageScriptReads { PageScriptReads(webView: webView, races: races, tunnel: tunnel) }
    private var deferredLoad: (url: URL, policy: PageDownloadPolicy)?
    private(set) var hasEnded = false
    let userScripts: PageUserScripts
    let servedFolderSet: PageServedFolders
    let faviconFinder: PageFaviconFinder
    let downloadSaver: PageDownloadSaver
    private(set) lazy var cover = PageCover(over: frame)
    let records = PageHistoryRecords()
    let reloadScroll = PageReloadScroll()
    private let elementCapture = PageElementCapture()
    private let drawTurns = PageDrawTurns()
    let tunnelLoads = PageTunnelLoads()
    let servedHistory = PageServedHistory()
    let races = PageScriptRaces()
    let sessionRestore = PageSessionRestore()
    let navigationEvents = PageNavigationEvents()
    let contextMenu = PageContextMenu()
    var pendingURL: URL?
    // Set from the call that starts a load, since WebKit reports `isLoading` only once the load begins.
    var isNavigating = false
    // The navigation a load, reload or history move started, so its cancel is told from one a later load replaced.
    var awaited: WKNavigation? {
        didSet { reloadScroll.forget() }
    }
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observations: [NSKeyValueObservation] = []

    public let agentID: String?
    /// The last navigation an agent made, here or on another Mac. A person's own browsing never changes it.
    public var agentNavigation: PageAgentNavigation?

    /// A page that saves its downloads in `downloadsFolder`, the user's Downloads folder unless given. `folders`
    /// serves the folder of a file the page loads; without one, a file loads as a file URL. With `markdown`, a
    /// Markdown file renders; without it, it shows as text. A served page that declares
    /// `<meta name="zen-theme" content="base">` takes `baseStylesheet`, and a served image, video, sound or
    /// text file takes `fileStylesheet`. With `code`, a text file shows its line numbers and
    /// colors. With `table`, a CSV or TSV file shows as a table. With `favicons`, a site's page finds its favicon.
    public init(
        downloadsFolder: URL? = nil, folders: PageFolderServer? = nil, markdown: PageMarkdown? = nil,
        baseStylesheet: String? = nil, fileStylesheet: String? = nil, code: PageCode? = nil,
        table: PageTable? = nil, favicons: PageFavicons? = nil, agentID: String? = nil
    ) {
        self.agentID = agentID
        self.downloadsFolder =
            downloadsFolder ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")
        userScripts = PageUserScripts(
            markdown: markdown, baseStylesheet: baseStylesheet, fileStylesheet: fileStylesheet, code: code,
            table: table)
        servedFolderSet = PageServedFolders(server: folders)
        faviconFinder = PageFaviconFinder(favicons)
        downloadSaver = PageDownloadSaver(into: self.downloadsFolder)
        super.init()
        servedFolderSet.page = self
        sessionRestore.page = self
        elementCapture.page = self
        servedHistory.page = self
        tunnelLoads.page = self
        navigationEvents.page = self
        contextMenu.page = self
        faviconFinder.page = self
        downloadSaver.page = self
        frame.onWindow = { [weak self] in
            guard let self, !self.hasEnded else { return }
            _ = self.webView
        }
    }

    private func makeWebView() -> PageWebView {
        let configuration = PageWebView.configuration(for: tunnel?.machine, agentID: agentID)
        let scripts = configuration.userContentController
        userScripts.install(in: scripts)
        userScripts.answerRenderer(of: self, in: scripts)
        let relay = PageConsoleRelay()
        scripts.add(relay, contentWorld: .page, name: PageConsoleRelay.name)
        let bridge = PageBridgeRelay()
        scripts.addScriptMessageHandler(bridge, contentWorld: .page, name: PageBridgeRelay.name)
        let paint = PagePaintRelay()
        scripts.add(paint, contentWorld: .defaultClient, name: PagePaintRelay.name)
        let webView = PageWebView(frame: frame.pageFrame, configuration: configuration)
        made = webView
        relay.page = self
        bridge.page = self
        paint.page = self
        #if DEBUG
            webView.isInspectable = true
        #endif
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = navigationEvents
        webView.uiDelegate = navigationEvents
        webView.onMenu = { [weak self] in self?.contextMenu.edit($0) }
        webView.onPress = { [weak self] in self?.contextMenu.forgetChoice() }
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
                        self.records.remember(in: self.webView)
                    }
                }
                moved(view, change)
            },
            webView.observe(\.title, changeHandler: changed),
            webView.observe(\.isLoading, changeHandler: loadingChanged),
            webView.observe(\.canGoBack, changeHandler: changed),
            webView.observe(\.canGoForward, changeHandler: changed),
        ]
        frame.show(webView, below: cover.view)
        startDeferredNavigation(in: webView)
        return webView
    }

    public convenience init(
        example: Data, theme: [String: String], markdown: PageMarkdown? = nil,
        onReady: (() -> Void)? = nil, onInteraction: (() -> Void)? = nil,
        onFocusChange: @escaping (Bool) -> Void
    ) {
        self.init()
        self.theme = theme
        let document = PageExample(example, markdown: markdown)
        document.onReady = onReady
        let view = document.makeView(theme: theme)
        view.onInteraction = onInteraction
        view.onFocus = { onFocusChange(true) }
        view.onResign = { onFocusChange(false) }
        made = view
        frame.show(view)
        awaited = view.load(URLRequest(url: document.url))
    }

    public func setExampleBackground(_ color: NSColor) {
        guard let made, made.navigationDelegate is PageExample else { return }
        made.underPageBackgroundColor = color
    }

    // The web view a load can start in now, nil while it is not made or the cover's image is still being read.
    var readyWebView: WKWebView? { cover.isLoading ? nil : made }

    private func startDeferredNavigation(in webView: WKWebView) {
        guard !cover.isLoading else { return }
        if sessionRestore.applyDeferred(in: webView) { return }
        if let (url, policy) = deferredLoad {
            deferredLoad = nil
            start(URLRequest(url: url), in: webView, downloadPolicy: policy)
        }
    }

    /// Whether the page's next document runs the Markdown renderer: only while it loads a Markdown file.
    public var carriesMarkdownRenderer: Bool {
        made?.configuration.userContentController.userScripts.contains { $0.source.contains(PageMarkdown.marker) }
            ?? false
    }

    /// Loads what was typed, as `TypedAddress` reads it, with a path on the tunnel's machine for a page on another
    /// machine. Throws, loading nothing, when it names nothing to load.
    public func load(_ typed: String, folder: URL? = nil) throws(PageRefusal) {
        load(try TypedAddress.url(from: typed, folder: folder, local: tunnel == nil))
    }

    public func load(_ url: URL) { load(url, downloadPolicy: .automatic) }

    /// Loads an agent's `navigation` and keeps it as `agentNavigation`. One `followed` from another Mac asks before it
    /// saves a download, since that Mac has saved it.
    public func load(_ navigation: PageAgentNavigation, followed: Bool = false) {
        agentNavigation = navigation
        load(navigation.url, downloadPolicy: followed ? .confirm : .automatic)
        delegate?.pageDidChange(self)
    }

    /// Loads the address the last load failed at again, asking before it saves a download, since a link may have
    /// started it.
    public func retryFailedLoad() {
        guard let url = failure?.url else { return }
        load(url, downloadPolicy: .confirm)
    }

    private func load(_ url: URL, downloadPolicy: PageDownloadPolicy) {
        servedFolderSet.cancelServing()
        sessionRestore.hold(nil)
        pendingURL = url
        isNavigating = true
        clearFailure()
        if let webView = readyWebView {
            start(URLRequest(url: url), in: webView, downloadPolicy: downloadPolicy)
        } else {
            sessionRestore.forgetDeferred()
            deferredLoad = (url, downloadPolicy)
        }
    }

    func clearFailure() {
        guard failure != nil else { return }
        failure = nil
        servedFolderSet.releaseRefused()
        delegate?.pageDidChange(self)
    }

    func start(_ request: URLRequest, in webView: WKWebView, downloadPolicy: PageDownloadPolicy = .confirm) {
        guard let url = request.url else { return }
        servedFolderSet.cancelServing()
        awaited = nil
        downloadSaver.forgetRequest()
        tunnelLoads.cancel()
        if let tunnel, url.isLoopback {
            tunnelLoads.open(request, through: tunnel, reloading: false, downloadPolicy: downloadPolicy)
        } else if url.isFileURL, servedFolderSet.serves {
            webView.stopLoading()
            servedFolderSet.serve(url, failed: failedToServe) { [weak self] served in
                guard let self else { return }
                self.loadServedURL(served, in: self.webView, downloadPolicy: downloadPolicy)
            }
        } else {
            if tunnel == nil { servedFolderSet.hold(folderServing: url) }
            loadRequest(request, in: webView, downloadPolicy: downloadPolicy)
        }
    }

    func loadRequest(_ request: URLRequest, in webView: WKWebView, downloadPolicy: PageDownloadPolicy) {
        guard let requested = request.url else { return }
        let url = requested.webKitForm
        var request = request
        request.url = url
        downloadSaver.requested(url, policy: downloadPolicy)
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
        return (sessionRestore.held ?? made?.interactionState as? Data).map(servedHistory.current)
    }

    /// Restores the page and serves any folders its saved history holds.
    public func restore(
        _ savedState: Data?, else url: URL, serving savedFolders: [URL: URL] = [:],
        refused: @escaping @MainActor () -> Void = {}
    ) {
        servedFolderSet.cancelServing()
        tunnelLoads.cancel()
        let state = tunnel == nil ? savedState : nil
        sessionRestore.hold(state)
        clearFailure()
        pendingURL = url
        isNavigating = true
        deferredLoad = nil
        sessionRestore.restore(state, else: url, serving: savedFolders, refused: refused)
    }

    /// Folder origins registered for the current page and its history.
    public var servedFolders: [URL: URL] { servedFolderSet.bases }

    /// The file the page shows, whether loaded as a file URL or served from its folder, else nil.
    public var source: URL? { url.flatMap(file(showing:)) }

    /// The address a later launch loads when WebKit refuses `sessionState`: the file or URL of the page beneath any
    /// failure.
    public var savedAddress: URL? { pageURL.map { file(showing: $0) ?? $0 } }

    func file(showing shown: URL) -> URL? { shown.isFileURL ? shown : servedFolderSet.file(at: shown) }

    private var servedFile: URL? { url.flatMap(servedFolderSet.file(at:)) }

    func carryScripts(for loaded: URL?) {
        let shown = loaded.map { tunnel?.remote($0) ?? $0 }
        let served = shown.map(servedFolderSet.serves) == true
        let loopback = shown?.isLoopback == true
        userScripts.carry(for: loaded, served: served, loopback: loopback, in: made)
    }

    func isServedURL(_ url: URL) -> Bool {
        let shown = tunnel?.remote(url) ?? url
        return servedFolderSet.serves(shown)
    }

    func receiveBridgeMessage(json: String, value: JSONValue) async -> String? {
        if messages.deliver(value) { return nil }
        guard let delegate else { return "This page has no parent pane." }
        return await delegate.page(self, didSendMessage: json)
    }

    func loadServedURL(_ url: URL, in webView: WKWebView, downloadPolicy: PageDownloadPolicy) {
        if let tunnel {
            tunnelLoads.cancel()
            tunnelLoads.open(URLRequest(url: url), through: tunnel, reloading: false, downloadPolicy: downloadPolicy)
        } else {
            loadRequest(URLRequest(url: url), in: webView, downloadPolicy: downloadPolicy)
        }
    }

    func failedToServe(_ folder: URL, _ error: Error) {
        uncover()
        failedBeforeCommit = true
        let missing = missing(after: error)
        failure = PageFailure(
            url: pendingURL, code: nil,
            message: "ZenTerm Server could not serve \(folder.path): \(error.localizedDescription)", missing: missing)
        if missing != nil { servedFolderSet.holdRefused(folder) }
        delegate?.pageDidChange(self)
        resumeWaiters()
        keepServedInHistory()
    }

    // A folder stays served while the page shows or can go back or forward to one of its files.
    func keepServedInHistory() {
        guard let made else { return servedFolderSet.releaseStaleHolds() }
        let list = made.backForwardList
        let local = (list.backList + list.forwardList).map(\.url) + downloadSaver.pendingURLs
        servedFolderSet.keep(needed: [pageURL].compactMap { $0 } + local.map { tunnel?.remote($0) ?? $0 })
    }

    private func missing(after refusal: Error) -> PageFailure.Missing? {
        switch refusal as? PageFolderRefusal {
        case .missing?: .folder
        case .unreachable?: tunnel.map { .machine($0.machine) }
        case nil: nil
        }
    }

    // The folder server answers 404 for a file its folder no longer holds, and that page loads.
    var missingServedFile: PageFailure? {
        guard records.status == 404, let file = pageURL.flatMap(servedFolderSet.file(at:)) else { return nil }
        return PageFailure(url: file, code: nil, message: "No file at \(file.path).", missing: .file)
    }

    func showMissingServedFile() {
        guard let missing = missingServedFile else { return }
        failedBeforeCommit = false
        failure = missing
        delegate?.pageDidChange(self)
    }

    /// Loads the failed file again once its folder, missing or out of reach when the page asked, is served.
    public func servedFolderReturned(_ folder: URL) {
        guard !hasEnded, !servedFolderSet.isServing, let missing = failure?.missing, missing != .file else { return }
        retryFailedLoad()
    }

    /// Reloads the page when it shows a file in `folder`, as `reload()` does.
    public func servedFolderChanged(_ folder: URL) {
        let shown = readyWebView?.url.map { tunnel?.remote($0) ?? $0 }
        let facts = FolderChangeFacts(
            ended: hasEnded, serving: servedFolderSet.isServing, opening: tunnelLoads.isOpening,
            coversCommitted: coversCommittedPage, base: servedFolders[folder]?.absoluteString,
            shown: shown?.absoluteString)
        guard reloadsOnFolderChange(facts: facts) else { return }
        reloadShown()
    }

    /// Loads the file the page shows at `folder`'s new `base`, with its history, since its URLs went with the old one.
    /// A page showing something else stays, and its history moves once Back or Forward reaches one of those URLs.
    public func servedFolderMoved(_ folder: URL, to base: URL) {
        guard !hasEnded, servedFolderSet.move(folder, to: base, showing: pageURL), let pageURL else { return }
        servedHistory.loadShown(pageURL)
    }

    /// The back and forward list with the page showing, newest first. Empty before the first load commits. A failure
    /// that covers the last committed page shows in its place, so that page is one back.
    public var history: [PageHistoryEntry] {
        guard let list = made?.backForwardList else { return [] }
        return records.entries(
            of: list, covered: coversCommittedPage, tunnel: tunnel, file: file(showing:), favicons: faviconFinder)
    }

    /// Moves to the history entry with `id` if it is still in the back or forward list.
    public func goToHistoryEntry(_ id: UUID) {
        guard let made else { return }
        let list = made.backForwardList
        if coversCommittedPage, let current = list.currentItem, records.knownID(of: current) == id {
            return clearFailure()
        }
        guard let item = (list.backList + list.forwardList).first(where: { records.knownID(of: $0) == id })
        else { return }
        follow(made.go(to: item))
    }

    @discardableResult
    public func goBack() -> Bool {
        if coversCommittedPage {
            clearFailure()
            return true
        }
        return follow(webView.goBack())
    }

    @discardableResult
    public func goForward() -> Bool {
        follow(webView.goForward())
    }

    /// `goBack` for an agent, which keeps the address it goes to as `agentNavigation`.
    public func goBackForAgent() -> Bool { keepAsAgentNavigation(moved: goBack()) }

    /// `goForward` for an agent, which keeps the address it goes to as `agentNavigation`.
    public func goForwardForAgent() -> Bool { keepAsAgentNavigation(moved: goForward()) }

    // WebKit can skip entries, and its `url` names the one it chose as soon as the move starts.
    private func keepAsAgentNavigation(moved: Bool) -> Bool {
        guard moved, let savedAddress else { return moved }
        agentNavigation = PageAgentNavigation(url: savedAddress)
        delegate?.pageDidChange(self)
        return true
    }

    @discardableResult
    private func follow(_ navigation: WKNavigation?) -> Bool {
        guard let navigation else { return false }
        tunnelLoads.cancel()
        awaited = navigation
        isNavigating = true
        clearFailure()
        return true
    }

    /// A page on another machine asks its tunnel again first, since the forward ends with the machine's login. A site
    /// found to have no favicon is asked again. After a failed load it retries the failed address. The page and its panels
    /// stay where they are scrolled.
    public func reload() {
        guard failure?.url == nil else { return retryFailedLoad() }
        reloadShown()
    }

    private func reloadShown() {
        guard !cover.isLoading else { return }
        guard let made else {
            _ = webView
            return
        }
        clearFailure()
        isNavigating = true
        let earlier = reloadScroll.pending
        awaited = nil
        faviconFinder.forgetMiss(for: faviconSite)
        if let tunnel, let url, url.isLoopback {
            tunnelLoads.cancel()
            tunnelLoads.open(URLRequest(url: url), through: tunnel, reloading: true, afterReload: earlier)
        } else if made.url == nil, let pendingURL {
            start(URLRequest(url: pendingURL), in: made)
        } else {
            awaited = made.reload()
            if let awaited, let url = made.url { reloadScroll.expect(awaited, at: url, after: earlier) }
        }
    }

    /// Does nothing while the page is hidden or a failure covers it, so keys never reach a page the person cannot see.
    public func focus() {
        guard let made, failure == nil else { return }
        frame.window?.makeFirstResponder(made)
    }

    public func end() {
        hasEnded = true
        reloadScroll.forget()
        servedFolderSet.end()
        cover.end()
        made?.configuration.userContentController.removeAllScriptMessageHandlers()
        made?.stopLoading()
        tunnelLoads.cancel()
        faviconFinder.end()
        tunnel?.close()
        visits.end()
        messages.end()
        downloadSaver.end()
        resumeWaiters()
        races.endAll()
        observations.removeAll()
    }

    /// Reads the cached image before starting a pending restore or load.
    public func prepareCover(reading image: @escaping @MainActor () async -> (image: CGImage, scale: CGFloat)?) {
        cover.prepare(reading: image) { [weak self] in
            if let self, let made = self.made { self.startDeferredNavigation(in: made) }
        }
    }

    public func waitForCover() async { await cover.waitForLoad() }

    /// Shows `image`, at `scale` pixels per point from the top left and never stretched, until the page first paints
    /// or WebKit finishes without reporting a paint. Does nothing once the page has painted.
    public func cover(with image: CGImage, scale: CGFloat) { cover.show(image, scale: scale) }

    func uncover() {
        if cover.remove() { delegate?.pageDidFinishLoad(self) }
    }

    /// What the page shows, with its pixels per point, drawn in or out of a window. Nil when the page has no web view
    /// or no size yet, WebKit cannot draw it, or the cover still shows and `beneathCover` is false. A page with no
    /// window never reports its paint, so its cover lifts only a second after its load finishes.
    public func drawnImage(beneathCover: Bool = false) async -> (image: CGImage, scale: CGFloat)? {
        try? await drawTurns.take { [self] in await drawn(nil, beneathCover: beneathCover) }
    }

    /// The first element `selector` matches, drawn as `drawnImage` draws the page and nil when that is. An element out
    /// of view is scrolled into it and the page put back after. Throws `PageElementError`, or `PageScriptError` when
    /// the page does not answer or loads another document meanwhile.
    public func drawnElement(
        _ selector: String, beneathCover: Bool = false
    ) async throws -> (image: CGImage, scale: CGFloat)? {
        try await drawTurns.take { [elementCapture] in
            try await elementCapture.drawn(selector, beneathCover: beneathCover)
        }
    }

    func drawableWebView(beneathCover: Bool) -> WKWebView? {
        guard !hasEnded, let made, beneathCover || cover.view == nil, made.bounds.width > 0, made.bounds.height > 0
        else { return nil }
        return made
    }

    // `rect` is in the web view's points and whole ones, nil for all of it.
    func drawn(_ rect: CGRect?, beneathCover: Bool) async -> (image: CGImage, scale: CGFloat)? {
        let configuration = rect.map { rect in
            let configuration = WKSnapshotConfiguration()
            configuration.rect = rect
            return configuration
        }
        guard let webView = drawableWebView(beneathCover: beneathCover),
            let shown = try? await webView.takeSnapshot(configuration: configuration),
            shown.size.width > 0, let image = shown.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        return (image, CGFloat(image.width) / shown.size.width)
    }

    /// Waits for the page in flight to finish and a Markdown file's diagrams to draw, at most `seconds`, then reads its title, at most 2 seconds more.
    public func settled(within seconds: Double) async -> PageLoad {
        let reads = reads
        let deadline = ContinuousClock.now + .seconds(seconds)
        if isNavigating || reads.webView.isLoading {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let id = UUID()
                loadWaiters[id] = continuation
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.loadWaiters.removeValue(forKey: id)?.resume()
                }
            }
        }
        var stillLoading =
            isNavigating || reads.webView.isLoading
            ? "The page was still loading after \(Int(seconds)) seconds." : nil
        if failure == nil, stillLoading == nil, userScripts.carriesMarkdown,
            await !reads.diagramsDrawn(within: ContinuousClock.now.duration(to: deadline))
        {
            stillLoading = "The page's diagrams were still drawing after \(Int(seconds)) seconds."
        }
        let shown = failure != nil ? nil : await reads.title()
        let error = failure?.message ?? stillLoading
        let title = failure == nil ? DisplayName.shown(shown) ?? self.title : self.title
        return PageLoad(url: url?.absoluteString, title: title, status: status, error: error)
    }

    /// The page's visible text, as its body's `innerText` reads. Throws `PageScriptError.timedOut` when the page
    /// does not answer within `seconds`, as when a script holds it in a loop.
    public func text(within seconds: Double) async throws -> String { try await reads.text(within: seconds) }

    /// Runs `script` as the body of an async function in the page's own world, and returns its value as JSON text,
    /// `null` for none. Throws `PageScriptError`: what the script threw, a value JSON cannot encode, a deadline
    /// passed, or a load that replaced the document.
    public func evaluate(_ script: String, within seconds: Double) async throws -> String {
        try await reads.evaluate(script, within: seconds)
    }

    /// The page's rendered links in document order, each with an http, https or file URL, the ones that
    /// load in a page. Throws `PageScriptError.timedOut` past `seconds`.
    public func links(within seconds: Double) async throws -> [PageLink] { try await reads.links(within: seconds) }

    /// The document's width past the viewport's, in CSS pixels, nil when it fits. Throws `PageScriptError.timedOut`
    /// past `seconds`.
    public func sidewaysOverflow(within seconds: Double) async throws -> PageOverflow? {
        try await reads.sidewaysOverflow(within: seconds)
    }

    /// Waits until the page's visible text contains `text`, at most `seconds`, across loads that replace the
    /// document. False at the deadline, and once a failed load covers the page.
    public func waitForText(_ text: String, within seconds: Double) async -> Bool {
        guard seconds > 0, !Task.isCancelled else { return false }
        return await reads.waitForText(
            text, within: seconds, isNavigating: { isNavigating }, hasFailed: { failure != nil },
            pause: pauseBetweenTextProbes)
    }

    func resumeWaiters() {
        isNavigating = false
        let waiters = loadWaiters.values
        loadWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func failed(
        _ error: Error, in navigation: WKNavigation? = nil, at requested: URL? = nil, beforeCommit: Bool = true
    ) {
        guard !servedFolderSet.isServing, !tunnelLoads.isOpening else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        reloadScroll.failed(navigation)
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
        let failed = (requested ?? shown.map { tunnel?.remote($0) ?? $0 }).map { servedFolderSet.file(at: $0) ?? $0 }
        let code = error.domain == NSURLErrorDomain ? URLError.Code(rawValue: error.code) : nil
        failedBeforeCommit = beforeCommit
        failure = PageFailure(url: failed ?? pendingURL, code: code, message: error.localizedDescription)
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    // WebKit ends the navigation that turned into a download with its legacy error 102, which WKError does not name,
    // though the page it was on stays.
    private static func becameDownload(_ error: NSError) -> Bool {
        error.domain == "WebKitErrorDomain" && error.code == 102
    }

    // WebKit ends a load it hands to its media player with error 204 while the media plays.
    private static func handedToPlugIn(_ error: NSError) -> Bool {
        error.domain == "WebKitErrorDomain" && error.code == 204
    }

    var faviconSite: String? {
        pageURL.flatMap { PageFavicons.site(of: $0, showing: file(showing: $0), on: tunnel?.machine) }
    }

    func keptForDownload() {
        keepServedInHistory()
        delegate?.pageDidChange(self)
        resumeWaiters()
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
